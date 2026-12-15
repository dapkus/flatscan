import Foundation

// Relief from parallax between the photos of one capture.
//
// The depth sensor reads a page's overall lie well and its fine shape badly: a gutter at
// a fold comes out shallow or not at all. The photos, taken a few centimetres apart as
// the hand moves, hold the missing shape the way two eyes do: print on paper that stands
// above the surface depth gave shifts between photos, in proportion to its height and to
// how far the phone moved.
//
// What is done here:
//   1. A plane through the depth points, and depth's own heights above it, as a start.
//   2. Patches of print are picked in the photo being flattened and found again in each
//      other photo, starting from where depth's surface and the tracked poses put them.
//   3. Per photo, one homography takes out what a wrong pose (and any tilt of the whole
//      surface) would cause. What is left is parallax: height error times a known factor.
//   4. Heights are solved per patch from all photos, checked against each other, and a
//      smooth sheet of corrections (free to kink at a crease) is laid through them.
//   5. The depth points are moved by that sheet. The overall plane stays depth's.
//
// It needs phone motion: with the photos closer together than a few millimetres the
// heights are noise, and nothing is changed.

public struct ParallaxOptions {
    /// Off unless asked for.
    public var enabled = false
    /// Photos are shrunk to about this width for matching.
    public var workWidth = 2016
    /// Half-size of a patch, in working pixels.
    public var patch = 10
    /// One patch per block of this many working pixels.
    public var step = 20
    /// How far the first, sparse search looks, in working pixels.
    public var coarseSearch = 14
    /// How far the search for every patch looks, once the photo is placed.
    public var search = 5
    /// Least texture: RMS gradient in a patch's weaker direction, grey levels per pixel.
    public var minTexture = 4.0
    /// Least correlation for a match to count.
    public var minScore = 0.75
    /// Cell of the sheet of corrections, metres.
    public var cell = 0.005
    /// Bend between neighbouring cells that costs one unit, metres. Larger bends cost in
    /// proportion (not in square), so a crease is affordable.
    public var bendScale = 0.0003
    /// The farthest photo must be at least this far from the one being flattened.
    public var minBaseline = 0.006
    /// The photos are believed about the height of a crease's cusp only when the
    /// farthest is at least this far away, metres: at half this the heights of single
    /// patches are known to a millimetre, which is the size of what is asked.
    public var witnessBaseline = 0.012
    /// Other photos needed. One pair has nothing to check it: on real mail a
    /// single extra photo moved the surface by up to 20 mm and lost the page.
    public var minOthers = 2
    /// Turns taken between placing the photos and solving the heights.
    public var rounds = 10
    /// How far a photo's camera is expected to be from where tracking put it: metres, radians.
    public var poseShift = 0.005
    public var poseTurn = 0.02
    /// Leave the surface's overall tilt as depth has it (true), or let the photos correct
    /// that too (false); its mean height is depth's either way.
    public var keepTilt = true
    /// Keep only relief finer than about this, metres (the half-width of the blur taken
    /// away); 0 keeps all of it. Broad relief is left to depth: its size from parallax
    /// rests on the distance between the photos, which hand motion of a few centimetres
    /// does not give to better than a part in five.
    public var detail = 0.04
    /// Corrections smaller than this, metres, are dropped, and those up to three times it
    /// are taken in part: a page lying flat shows a millimetre or two by itself.
    public var floor = 0.0015
    /// How much longer, in percent along either axis, the relief may make the surface; when it
    /// would make it longer, its heights are scaled down until it does not (0 or less: no limit,
    /// the default). Relief makes the surface longer, never shorter, so the page unrolls larger:
    /// 0.3 to 1.6 % on crumpled sheets. Much of that is true, the paper's own fine relief, and a
    /// limit takes real shape with it (a book's gutter loses two thirds of its depth at 0.15 %);
    /// for experiments. `ParallaxReport.lengthGainPercent` says how much longer it made it.
    public var maxLengthGain = 0.0
    /// The same limit where the photos run because they can measure
    /// (`FlattenOptions.reliefWhenPhotosMeasure`), percent. Paper does not stretch: on the
    /// crumpled sweeps the whole relief drew the page 1.4% longer than its print (scale
    /// 0.975 to 1.014 on one, 1.003 to 1.015 on another); held to 0.5% the placement gain
    /// stays (sim 2.02 to 1.63 and 1.40 to 1.01 mm) and so does the page's size.
    public var measuredLengthGain = 0.5
    /// There, the unrolled sheet refitted on the relief may change by what the relief adds
    /// and by this share more (of its length, either way), or the relief is refused: a
    /// fold fit that turns the page several millimetres wider went astray, not the paper.
    public var outlineSlack = 0.005
    /// No strip of the page, `stripWidth` wide, may be drawn longer than depth's surface draws
    /// it by more than this share; the heights about it are scaled down (0: no limit, the
    /// default). See `measuredStripStretch`.
    public var maxStripStretch = 0.0
    /// The width of those strips, metres (rounded to whole cells).
    public var stripWidth = 0.005
    /// The same where the photos run because they can measure. On a sweep the relief stepped
    /// a few millimetres at a fold and drew a line of text there a third taller (a 5 mm strip
    /// 27% longer); held to 10% it is drawn as depth alone draws it. 12% leaves it tall, and so
    /// do 8 to 12% over 10 mm strips. The limit costs a crumpled sweep its placement gain
    /// (sim 1.01 to 1.49 mm), though its worst strip is only 13%.
    public var measuredStripStretch = 0.10
    /// Relief never makes the paper shorter: a refit whose unrolled sheet shrinks by more
    /// than this share is refused too.
    public var shrinkSlack = 0.0025
    /// Use this one of the other photos alone; for experiments.
    public var only: Int? = nil
    public var sheetRounds = 8
    /// The typical patch's height must be known at least this well, metres.
    public var maxHeightSigma = 0.0015
    public var minFeatures = 150
    /// No correction larger than this, metres.
    public var maxChange = 0.04
    /// The corrections are multiplied by this. 1 is what the geometry says; for experiments.
    public var gain = 1.0
    /// Let a large bend cost a fixed amount rather than one in proportion.
    public var sharpCreases = true
    /// The fold fit's charge for each extra crease or bend is multiplied by this when it is
    /// run again on the corrected surface, whose relief is print followed, not noise.
    public var fitPenalty = 0.5
    public init() {}
}

/// Another photo of the same capture, decoded, in sensor orientation.
public struct ExtraStill {
    public var record: StillRecord
    public var image: RGB8Image
    public init(record: StillRecord, image: RGB8Image) { self.record = record; self.image = image }
}

public struct ParallaxReport: Codable, Equatable {
    /// Whether the depth points were corrected.
    public var used: Bool
    /// Why not, when not.
    public var reason: String?
    /// Other photos that could be placed.
    public var stills: Int
    /// Distance of each from the photo being flattened, mm.
    public var baselinesMM: [Double]
    public var features: Int
    public var kept: Int
    /// Disagreement between photos about a patch's place, pixels of the photo as stored.
    public var matchNoisePixels: Double?
    /// How well the typical patch's height is known, mm.
    public var heightSigmaMM: Double?
    /// How far the depth points were moved, mm.
    public var changeRmsMM: Double?
    public var changeMaxMM: Double?
    /// How much longer the relief would make the surface along the plane's two axes, percent,
    /// at full height.
    public var lengthGainPercent: [Double]?
    /// What the heights were scaled by to keep within `maxLengthGain` (1: not at all).
    public var heightScale: Double?
    /// How much longer the relief draws the worst strip of the page, `stripWidth` wide, than
    /// depth's surface does, percent (after `maxStripStretch`).
    public var stripStretchPercent: Double?
    public var seconds: Double
}

/// One photo ready for matching.
struct ParallaxView {
    var gray: GrayImage
    var k: Intrinsics
    var worldToCamera: Mat4
}

/// Luminance raster, 0…255.
struct GrayImage {
    let width: Int
    let height: Int
    var v: [Float]

    /// `image` averaged over factor × factor blocks.
    init(_ image: RGB8Image, factor f: Int) {
        let w = image.width / f, h = image.height / f
        width = w; height = h
        var out = [Float](repeating: 0, count: w * h)
        let iw = image.width
        let scale = 1 / Float(f * f * 1000)
        image.pixels.withUnsafeBufferPointer { p in
            out.withUnsafeMutableBufferPointer { o in
                for y in 0..<h {
                    for x in 0..<w {
                        var s = 0
                        for dy in 0..<f {
                            var i = ((y * f + dy) * iw + x * f) * 3
                            for _ in 0..<f {
                                s += 299 * Int(p[i]) + 587 * Int(p[i + 1]) + 114 * Int(p[i + 2])
                                i += 3
                            }
                        }
                        o[y * w + x] = Float(s) * scale
                    }
                }
            }
        }
        v = out
    }
}

extension Intrinsics {
    /// The intrinsics of a raster averaged over factor × factor blocks: new pixel i sits
    /// at old f·i + (f − 1)/2.
    func binned(_ f: Int) -> Intrinsics {
        let s = Double(f)
        return Intrinsics(fx: fx / s, fy: fy / s, cx: (cx - (s - 1) / 2) / s, cy: (cy - (s - 1) / 2) / s)
    }
}

/// Values on a square grid over a plane, read bilinearly; outside, the nearest edge.
struct PlaneGrid {
    var a0: Double, b0: Double, cell: Double
    var nx: Int, ny: Int
    var v: [Double]

    func at(_ a: Double, _ b: Double) -> Double {
        let x = max(0, min(Double(nx - 1), (a - a0) / cell))
        let y = max(0, min(Double(ny - 1), (b - b0) / cell))
        let i = min(Int(x), max(0, nx - 2)), j = min(Int(y), max(0, ny - 2))
        let i1 = min(i + 1, nx - 1), j1 = min(j + 1, ny - 1)
        let tx = x - Double(i), ty = y - Double(j)
        let top = v[j * nx + i] * (1 - tx) + v[j * nx + i1] * tx
        let bottom = v[j1 * nx + i] * (1 - tx) + v[j1 * nx + i1] * tx
        return top * (1 - ty) + bottom * ty
    }
}

/// The sheet of height corrections: add `delta` along the plane's normal.
public struct ReliefField {
    var frame: PlaneFrame
    var grid: PlaneGrid
    /// Depth's own heights above the plane, on the same grid.
    var base: PlaneGrid
    /// The patches of print the sheet was laid through, each where the photos put it.
    /// The sheet is smooth over centimetres and drops what is small; these are not, and
    /// a crease's cusp is read from them (CuspHeight.swift).
    var patches: [ReliefPatch] = []
    /// True when the photos can name a height to a fraction of a millimetre: two other
    /// photos at least, the farthest far enough away (`ParallaxOptions.witnessBaseline`).
    var namesHeights = false

    /// One row per grid node: world x, y, z of the node on depth's surface, the
    /// correction in metres, the plane's normal, and the node's column and row. For looking at the sheet outside the library.
    public func table() -> [[Double]] {
        var rows: [[Double]] = []
        for j in 0..<grid.ny {
            for i in 0..<grid.nx {
                let a = grid.a0 + Double(i) * grid.cell, b = grid.b0 + Double(j) * grid.cell
                let p = frame.toWorld(Vec3(a, b, base.v[j * grid.nx + i]))
                rows.append([p.x, p.y, p.z, grid.v[j * grid.nx + i], frame.n.x, frame.n.y, frame.n.z, Double(i), Double(j)])
            }
        }
        return rows
    }

    /// Correction at a world point, metres along the plane's normal (toward the camera).
    public func delta(at p: Vec3) -> Double {
        let q = frame.toLocal(p)
        return grid.at(q.x, q.y)
    }
    public func corrected(_ p: Vec3) -> Vec3 { p + frame.n * delta(at: p) }
}

/// One patch of print as the photos place it.
struct ReliefPatch {
    /// Where the paper is, world: on the sight line of the patch's middle in the photo
    /// being flattened, at the height the other photos' view of it gives.
    var at: Vec3
    /// That height above depth's surface, and how well it is known, metres.
    var height: Double
    var sigma: Double
    /// The patch's width on the paper, metres: a height is a mean over this.
    var width: Double
}

/// A homography fitted in centred, scaled coordinates.
struct FittedHomography {
    var c: Vec2, s: Double
    var h: [Double]   // 8 numbers; the ninth is 1

    static let identity = FittedHomography(c: Vec2(0, 0), s: 1, h: [1, 0, 0, 0, 1, 0, 0, 0])

    func apply(_ p: Vec2) -> Vec2 {
        let x = (p.x - c.x) / s, y = (p.y - c.y) / s
        let w = h[6] * x + h[7] * y + 1
        return Vec2((h[0] * x + h[1] * y + h[2]) / w * s + c.x, (h[3] * x + h[4] * y + h[5]) / w * s + c.y)
    }
}

/// Homography taking `src` to `dst`, least squares with far-off pairs weighted down.
func fitHomographyRobust(_ src: [Vec2], _ dst: [Vec2], floor: Double = 0.3) -> FittedHomography? {
    let n = src.count
    guard n >= 12, dst.count == n else { return nil }
    var cx = 0.0, cy = 0.0
    for p in src { cx += p.x; cy += p.y }
    cx /= Double(n); cy /= Double(n)
    var spread = 0.0
    for p in src { spread += ((p.x - cx) * (p.x - cx) + (p.y - cy) * (p.y - cy)).squareRoot() }
    let s = max(1e-9, spread / Double(n))
    var fit = FittedHomography(c: Vec2(cx, cy), s: s, h: [1, 0, 0, 0, 1, 0, 0, 0])
    var w = [Double](repeating: 1, count: n)
    for round in 0..<5 {
        var ata = [Double](repeating: 0, count: 64), atb = [Double](repeating: 0, count: 8)
        for i in 0..<n where w[i] > 0 {
            let x = (src[i].x - cx) / s, y = (src[i].y - cy) / s
            let u = (dst[i].x - cx) / s, v = (dst[i].y - cy) / s
            let r1 = [x, y, 1, 0, 0, 0, -u * x, -u * y]
            let r2 = [0, 0, 0, x, y, 1, -v * x, -v * y]
            for a in 0..<8 {
                atb[a] += w[i] * (r1[a] * u + r2[a] * v)
                for b in 0..<8 { ata[a * 8 + b] += w[i] * (r1[a] * r1[b] + r2[a] * r2[b]) }
            }
        }
        guard let h = solveLinearSystem(ata, atb, n: 8) else { return round == 0 ? nil : fit }
        fit.h = h
        var res = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let q = fit.apply(src[i])
            res[i] = ((q.x - dst[i].x) * (q.x - dst[i].x) + (q.y - dst[i].y) * (q.y - dst[i].y)).squareRoot()
        }
        let knee = max(floor, 2.5 * 1.4826 * median(res))
        for i in 0..<n { w[i] = res[i] <= knee ? 1 : (res[i] <= 3 * knee ? knee / res[i] : 0) }
    }
    return fit
}

/// Finds a patch of `ref` (centre u, v; half-size P) in `other` near `centre`, where one
/// step in `ref` is the step `a` in `other`. Offsets up to ±S reference pixels are tried.
/// Returns where the patch's centre lies in `other`, and the correlation there.
func matchPatch(ref: GrayImage, u: Int, v: Int, other: GrayImage, centre: Vec2,
                a: (Double, Double, Double, Double), search S: Int, patch P: Int,
                window: inout [Float]) -> (at: Vec2, score: Double)? {
    let R = P + S, M = 2 * R + 1, T = 2 * P + 1
    if window.count < M * M { window = [Float](repeating: 0, count: M * M) }
    let ow = other.width, oh = other.height
    // The neighbourhood in `other`, drawn in the reference patch's geometry.
    let ok: Bool = other.v.withUnsafeBufferPointer { o in
        window.withUnsafeMutableBufferPointer { wdw in
            for j in 0..<M {
                let dy = Double(j - R)
                for i in 0..<M {
                    let dx = Double(i - R)
                    let x = centre.x + a.0 * dx + a.1 * dy, y = centre.y + a.2 * dx + a.3 * dy
                    guard x >= 0, y >= 0, x < Double(ow - 1), y < Double(oh - 1) else { return false }
                    let x0 = Int(x), y0 = Int(y)
                    let tx = Float(x - Double(x0)), ty = Float(y - Double(y0))
                    let k = y0 * ow + x0
                    let top = o[k] * (1 - tx) + o[k + 1] * tx
                    let bottom = o[k + ow] * (1 - tx) + o[k + ow + 1] * tx
                    wdw[j * M + i] = top * (1 - ty) + bottom * ty
                }
            }
            return true
        }
    }
    guard ok else { return nil }
    let count = Float(T * T)
    var scores = [Float](repeating: -2, count: (2 * S + 1) * (2 * S + 1))
    var best = -2 as Float, bi = 0, bj = 0
    ref.v.withUnsafeBufferPointer { r in
        window.withUnsafeBufferPointer { wdw in
            var tSum = 0 as Float, tSq = 0 as Float
            for j in 0..<T {
                let row = (v - P + j) * ref.width + (u - P)
                for i in 0..<T { let t = r[row + i]; tSum += t; tSq += t * t }
            }
            let tVar = tSq - tSum * tSum / count
            guard tVar > 1 else { return }
            for oj in 0...(2 * S) {
                for oi in 0...(2 * S) {
                    var wSum = 0 as Float, wSq = 0 as Float, cross = 0 as Float
                    for j in 0..<T {
                        let rrow = (v - P + j) * ref.width + (u - P)
                        let wrow = (oj + j) * M + oi
                        for i in 0..<T {
                            let x = wdw[wrow + i]
                            wSum += x; wSq += x * x; cross += x * r[rrow + i]
                        }
                    }
                    let wVar = wSq - wSum * wSum / count
                    guard wVar > 1 else { continue }
                    let sc = (cross - wSum * tSum / count) / (wVar * tVar).squareRoot()
                    scores[oj * (2 * S + 1) + oi] = sc
                    if sc > best { best = sc; bi = oi; bj = oj }
                }
            }
        }
    }
    guard best > -1, bi > 0, bj > 0, bi < 2 * S, bj < 2 * S else { return nil }
    let W = 2 * S + 1
    func peak(_ lo: Float, _ mid: Float, _ hi: Float) -> Double {
        guard lo > -1.5, hi > -1.5 else { return 0 }
        let d = Double(lo - 2 * mid + hi)
        return d < -1e-9 ? max(-0.5, min(0.5, 0.5 * Double(lo - hi) / d)) : 0
    }
    let sx = peak(scores[bj * W + bi - 1], best, scores[bj * W + bi + 1])
    let sy = peak(scores[(bj - 1) * W + bi], best, scores[(bj + 1) * W + bi])
    let dx = Double(bi - S) + sx, dy = Double(bj - S) + sy
    return (Vec2(centre.x + a.0 * dx + a.1 * dy, centre.y + a.2 * dx + a.3 * dy), Double(best))
}

/// The correction sheet for `points` (world coordinates of the surface as depth gave it),
/// from the photo `reference` and the `others`. `eye` is where the reference camera is.
func parallaxRelief(reference: ParallaxView, others: [ParallaxView], points: [Vec3],
                    options opt: ParallaxOptions, pixelScale: Double = 1,
                    log: ((String) -> Void)? = nil) -> (field: ReliefField?, report: ParallaxReport) {
    let t0 = ProcessInfo.processInfo.systemUptime
    let refToWorld = reference.worldToCamera.inverseRigid
    let eye = refToWorld.t
    let baselines = others.map { ($0.worldToCamera.inverseRigid.t - eye).length }
    var report = ParallaxReport(used: false, reason: nil, stills: others.count,
                                baselinesMM: baselines.map { ($0 * 10000).rounded() / 10 },
                                features: 0, kept: 0, seconds: 0)
    func giveUp(_ why: String) -> (ReliefField?, ParallaxReport) {
        report.reason = why
        report.seconds = ((ProcessInfo.processInfo.systemUptime - t0) * 1000).rounded() / 1000
        return (nil, report)
    }
    guard !others.isEmpty else { return giveUp("no other photos") }
    guard others.count >= opt.minOthers else {
        return giveUp("only \(others.count) other photo(s); \(opt.minOthers) are needed to cross-check")
    }
    guard (baselines.max() ?? 0) >= opt.minBaseline else {
        return giveUp(String(format: "the phone moved %.1f mm between photos; %.0f mm is needed",
                             (baselines.max() ?? 0) * 1000, opt.minBaseline * 1000))
    }
    guard points.count >= 50, let plane = fitPlane(points) else { return giveUp("no surface") }
    var centroid = Vec3.zero
    for p in points { centroid += p }
    centroid = centroid / Double(points.count)
    let frame = PlaneFrame(plane: plane, origin: centroid, toward: eye)

    // Depth's heights above the plane, on a grid.
    var lo = Vec2(.infinity, .infinity), hi = Vec2(-.infinity, -.infinity)
    let local = points.map { frame.toLocal($0) }
    for q in local { lo = Vec2(min(lo.x, q.x), min(lo.y, q.y)); hi = Vec2(max(hi.x, q.x), max(hi.y, q.y)) }
    let cell = opt.cell
    let pad = 2.0 * cell
    let nx = Int(((hi.x - lo.x + 2 * pad) / cell).rounded(.up)) + 1
    let ny = Int(((hi.y - lo.y + 2 * pad) / cell).rounded(.up)) + 1
    guard nx >= 4, ny >= 4, nx * ny <= 400_000 else { return giveUp("no surface") }
    var zd = PlaneGrid(a0: lo.x - pad, b0: lo.y - pad, cell: cell, nx: nx, ny: ny,
                       v: [Double](repeating: 0, count: nx * ny))
    var cnt = [Double](repeating: 0, count: nx * ny)
    for q in local {
        let i = Int(((q.x - zd.a0) / cell).rounded()), j = Int(((q.y - zd.b0) / cell).rounded())
        guard i >= 0, j >= 0, i < nx, j < ny else { continue }
        zd.v[j * nx + i] += q.z; cnt[j * nx + i] += 1
    }
    var has = [Bool](repeating: false, count: nx * ny)
    for k in 0..<(nx * ny) where cnt[k] > 0 { zd.v[k] /= cnt[k]; has[k] = true }
    // Empty cells take their neighbours' mean, outward from the data.
    var filled = has
    for _ in 0..<(nx + ny) {
        var changed = false
        var next = zd.v, nextFilled = filled
        for j in 0..<ny {
            for i in 0..<nx where !filled[j * nx + i] {
                var s = 0.0, c = 0.0
                if i > 0, filled[j * nx + i - 1] { s += zd.v[j * nx + i - 1]; c += 1 }
                if i < nx - 1, filled[j * nx + i + 1] { s += zd.v[j * nx + i + 1]; c += 1 }
                if j > 0, filled[(j - 1) * nx + i] { s += zd.v[(j - 1) * nx + i]; c += 1 }
                if j < ny - 1, filled[(j + 1) * nx + i] { s += zd.v[(j + 1) * nx + i]; c += 1 }
                if c > 0 { next[j * nx + i] = s / c; nextFilled[j * nx + i] = true; changed = true }
            }
        }
        zd.v = next; filled = nextFilled
        if !changed { break }
    }

    // Where the reference photo's pixel (u, v) meets depth's surface raised by h. Local.
    let eyeLocal = frame.toLocal(eye)
    let kr = reference.k
    func hit(_ u: Double, _ v: Double, _ h: Double) -> Vec3? {
        let d = refToWorld.r * kr.ray(u: u, v: v)
        let dl = Vec3(d.dot(frame.e1), d.dot(frame.e2), d.dot(frame.n))
        guard dl.z < -1e-6 else { return nil }
        var z = h
        var p = Vec3.zero
        for _ in 0..<5 {
            let lambda = (z - eyeLocal.z) / dl.z
            p = eyeLocal + dl * lambda
            z = zd.at(p.x, p.y) + h
        }
        return p
    }

    // MARK: patches of print in the reference photo
    let g = reference.gray
    let W = g.width, H = g.height, P = opt.patch
    guard W > 4 * P + 8, H > 4 * P + 8 else { return giveUp("photo too small") }
    // Integral images of the gradient products.
    let IW = W + 1
    var ixx = [Double](repeating: 0, count: IW * (H + 1))
    var iyy = ixx, ixy = ixx
    g.v.withUnsafeBufferPointer { p in
        for y in 1..<(H - 1) {
            var rxx = 0.0, ryy = 0.0, rxy = 0.0
            for x in 1..<(W - 1) {
                let gx = Double(p[y * W + x + 1] - p[y * W + x - 1]) * 0.5
                let gy = Double(p[(y + 1) * W + x] - p[(y - 1) * W + x]) * 0.5
                rxx += gx * gx; ryy += gy * gy; rxy += gx * gy
                let k = (y + 1) * IW + x + 1
                ixx[k] = ixx[k - IW] + rxx; iyy[k] = iyy[k - IW] + ryy; ixy[k] = ixy[k - IW] + rxy
            }
            let k = (y + 1) * IW + W
            ixx[k] = ixx[k - 1 - IW + IW]; iyy[k] = iyy[k - 1]; ixy[k] = ixy[k - 1]
            ixx[k] = ixx[k - 1]
        }
        for x in 0...W {
            let k = H * IW + x
            ixx[k] = ixx[k - IW]; iyy[k] = iyy[k - IW]; ixy[k] = ixy[k - IW]
        }
    }
    func boxSum(_ t: [Double], _ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> Double {
        t[(y1 + 1) * IW + x1 + 1] - t[y0 * IW + x1 + 1] - t[(y1 + 1) * IW + x0] + t[y0 * IW + x0]
    }
    struct Feature {
        var u: Int, v: Int
        var strength: Double
        var a: Double, b: Double            // on the plane
        var world: Vec3                      // on depth's surface
        var raised: Vec3                     // the same pixel's point one millimetre higher
        var wu: Vec3, wv: Vec3               // the surface points one pixel right and down
    }
    var feats: [Feature] = []
    let area = Double((2 * P + 1) * (2 * P + 1))
    let border = P + opt.coarseSearch + 2
    var by = border
    while by + opt.step <= H - border {
        var bx = border
        while bx + opt.step <= W - border {
            var bestS = 0.0, bu = 0, bv = 0
            var y = by
            while y < by + opt.step {
                var x = bx
                while x < bx + opt.step {
                    let sxx = boxSum(ixx, x - P, y - P, x + P, y + P)
                    let syy = boxSum(iyy, x - P, y - P, x + P, y + P)
                    let sxy = boxSum(ixy, x - P, y - P, x + P, y + P)
                    let lmin = 0.5 * ((sxx + syy) - ((sxx - syy) * (sxx - syy) + 4 * sxy * sxy).squareRoot())
                    if lmin > bestS { bestS = lmin; bu = x; bv = y }
                    x += 2
                }
                y += 2
            }
            bx += opt.step
            let strength = (max(0, bestS) / area).squareRoot()
            guard strength >= opt.minTexture else { continue }
            guard let p = hit(Double(bu), Double(bv), 0), let pr = hit(Double(bu), Double(bv), 0.001),
                  let pu = hit(Double(bu) + 1, Double(bv), 0), let pv = hit(Double(bu), Double(bv) + 1, 0) else { continue }
            // On the surface depth saw, not beyond it.
            let ci = Int(((p.x - zd.a0) / cell).rounded()), cj = Int(((p.y - zd.b0) / cell).rounded())
            guard ci >= 0, cj >= 0, ci < nx, cj < ny, has[cj * nx + ci] else { continue }
            feats.append(Feature(u: bu, v: bv, strength: strength, a: p.x, b: p.y, world: frame.toWorld(p),
                                 raised: frame.toWorld(pr), wu: frame.toWorld(pu), wv: frame.toWorld(pv)))
        }
        by += opt.step
    }
    report.features = feats.count
    guard feats.count >= opt.minFeatures else { return giveUp("too little print to follow (\(feats.count) patches)") }

    // MARK: the same patches in the other photos
    let n = feats.count
    struct PlacedStill {
        var si: Int; var k: Intrinsics; var worldToCamera: Mat4; var pairs: [(i: Int, at: Vec2)]
        var nudged = [Double](repeating: 0, count: 6)
    }
    var views: [PlacedStill] = []
    var window: [Float] = []
    var placed = 0
    for (si, other) in others.enumerated() where baselines[si] >= 0.002 && (opt.only == nil || opt.only == si) {
        let ks = other.k, w2c = other.worldToCamera
        func proj(_ p: Vec3) -> Vec2? { ks.project(w2c.transformPoint(p)) }
        var pred = [Vec2?](repeating: nil, count: n)
        var aff = [(Double, Double, Double, Double)](repeating: (1, 0, 0, 1), count: n)
        for i in 0..<n {
            let f = feats[i]
            guard let q = proj(f.world), let qu = proj(f.wu), let qv = proj(f.wv) else { continue }
            pred[i] = q
            aff[i] = (qu.x - q.x, qv.x - q.x, qu.y - q.y, qv.y - q.y)
        }
        // A sparse, wide search places the photo.
        let stride = max(1, n / 300)
        var src: [Vec2] = [], dst: [Vec2] = []
        var i = 0
        while i < n {
            if let q = pred[i], let m = matchPatch(ref: g, u: feats[i].u, v: feats[i].v, other: other.gray, centre: q,
                                                   a: aff[i], search: opt.coarseSearch, patch: P, window: &window),
               m.score >= opt.minScore {
                src.append(q); dst.append(m.at)
            }
            i += stride
        }
        guard src.count >= 30, let coarse = fitHomographyRobust(src, dst, floor: 1) else {
            log?(String(format: "parallax: photo %d could not be placed (%d of %d patches found)", si, src.count, (n + stride - 1) / stride))
            continue
        }
        // Then every patch, near where the placed photo puts it.
        var found = [Vec2?](repeating: nil, count: n)
        src = []; dst = []
        for i in 0..<n {
            guard let q = pred[i] else { continue }
            if let m = matchPatch(ref: g, u: feats[i].u, v: feats[i].v, other: other.gray, centre: coarse.apply(q),
                                  a: aff[i], search: opt.search, patch: P, window: &window), m.score >= opt.minScore {
                found[i] = m.at
                src.append(q); dst.append(m.at)
            }
        }
        guard src.count >= max(30, opt.minFeatures / 3) else {
            log?("parallax: photo \(si) matched too few patches (\(src.count))")
            continue
        }
        placed += 1
        var pairs: [(i: Int, at: Vec2)] = []
        for i in 0..<n { if let at = found[i] { pairs.append((i, at)) } }
        views.append(PlacedStill(si: si, k: ks, worldToCamera: w2c, pairs: pairs))
    }
    report.stills = placed
    guard placed >= 1 else { return giveUp("no other photo could be placed") }
    // One photo has nothing to check it against: a flat page read from a single pair showed
    // 2 mm RMS of relief that is not there.
    guard placed >= opt.minOthers else {
        return giveUp("only \(placed) other photo(s) could be placed; \(opt.minOthers) are needed to cross-check")
    }

    // Where each photo was taken from and how high each patch of paper stands are settled
    // together, in turns. Tracking places a photo to a few millimetres and a fraction of a
    // degree, which is as much as the parallax being measured; the print itself places it
    // far better. One thing print cannot tell apart from a camera's move is a tilt of the
    // whole surface: that is left as depth has it, by taking the best plane out of the
    // heights each turn.
    var h = [Double](repeating: 0, count: n)
    var sumGG = [Double](repeating: 0, count: n)
    var base = [Vec3](repeating: .zero, count: n), rise = [Vec3](repeating: .zero, count: n)
    func place() {
        for i in 0..<n {
            let f = feats[i]
            guard let p0 = hit(Double(f.u), Double(f.v), h[i]), let p1 = hit(Double(f.u), Double(f.v), h[i] + 0.001) else { continue }
            base[i] = frame.toWorld(p0)
            rise[i] = (frame.toWorld(p1) - base[i]) * 1000
        }
    }
    let pixelNoise = 0.2
    for round in 0..<opt.rounds {
        place()
        // Each photo's camera, nudged to fit the patches where they now stand.
        for vi in views.indices {
            let k = views[vi].k
            for _ in 0..<2 {
                let w2c = views[vi].worldToCamera
                var ata = [Double](repeating: 0, count: 36), atb = [Double](repeating: 0, count: 6)
                var res: [Double] = []
                res.reserveCapacity(views[vi].pairs.count)
                for p in views[vi].pairs {
                    let c = w2c.transformPoint(base[p.i])
                    guard let q = k.project(c) else { res.append(.infinity); continue }
                    let ex = p.at.x - q.x, ey = p.at.y - q.y
                    res.append((ex * ex + ey * ey).squareRoot())
                }
                let knee = max(0.3, 2.5 * 1.4826 * median(res.filter { $0.isFinite }))
                for (m, p) in views[vi].pairs.enumerated() where res[m].isFinite {
                    let c = w2c.transformPoint(base[p.i])
                    let q = k.project(c)!
                    let wgt = res[m] <= knee ? 1 : (res[m] <= 3 * knee ? knee / res[m] : 0)
                    guard wgt > 0 else { continue }
                    // The projection's change with a small turn w and shift t of the camera:
                    // the point becomes c + w × c + t.
                    let iz = 1 / c.z
                    let jx = [k.fx * iz, 0, -k.fx * c.x * iz * iz], jy = [0, k.fy * iz, -k.fy * c.y * iz * iz]
                    // d(w × c)/dw, one row per component of w.
                    let dw = [[0, -c.z, c.y], [c.z, 0, -c.x], [-c.y, c.x, 0]]
                    var rx = [Double](repeating: 0, count: 6), ry = [Double](repeating: 0, count: 6)
                    for a in 0..<3 {
                        rx[a] = jx[0] * dw[a][0] + jx[1] * dw[a][1] + jx[2] * dw[a][2]
                        ry[a] = jy[0] * dw[a][0] + jy[1] * dw[a][1] + jy[2] * dw[a][2]
                        rx[3 + a] = jx[a]; ry[3 + a] = jy[a]
                    }
                    let ex = p.at.x - q.x, ey = p.at.y - q.y
                    for a in 0..<6 {
                        atb[a] += wgt * (rx[a] * ex + ry[a] * ey)
                        for b in 0..<6 { ata[a * 6 + b] += wgt * (rx[a] * rx[b] + ry[a] * ry[b]) }
                    }
                }
                // Not far from where tracking put it.
                for a in 0..<6 {
                    let s = pixelNoise / (a < 3 ? opt.poseTurn : opt.poseShift)
                    ata[a * 6 + a] += s * s
                    atb[a] -= s * s * views[vi].nudged[a]
                }
                guard let d = solveLinearSystem(ata, atb, n: 6) else { break }
                for a in 0..<6 { views[vi].nudged[a] += d[a] }
                let nudge = Mat4(r: Mat3.rotation(Vec3(d[0], d[1], d[2])), t: Vec3(d[3], d[4], d[5]))
                views[vi].worldToCamera = nudge * w2c
            }
        }
        // Each patch's height, from every photo that saw it.
        var sumGR = [Double](repeating: 0, count: n)
        for i in 0..<n { sumGG[i] = 0 }
        for v in views {
            for p in v.pairs {
                guard let q = v.k.project(v.worldToCamera.transformPoint(base[p.i])),
                      let q1 = v.k.project(v.worldToCamera.transformPoint(base[p.i] + rise[p.i] * 0.001)) else { continue }
                let gx = (q1.x - q.x) * 1000, gy = (q1.y - q.y) * 1000
                sumGR[p.i] += gx * (p.at.x - q.x) + gy * (p.at.y - q.y)
                sumGG[p.i] += gx * gx + gy * gy
            }
        }
        if round == opt.rounds - 1 { break }
        var ata = [Double](repeating: 0, count: 9), atb = [Double](repeating: 0, count: 3)
        for i in 0..<n where sumGG[i] > 0 {
            h[i] = max(-opt.maxChange, min(opt.maxChange, h[i] + sumGR[i] / sumGG[i]))
            let row = [1, feats[i].a, feats[i].b]
            for a in 0..<3 {
                atb[a] += sumGG[i] * row[a] * h[i]
                for b in 0..<3 { ata[a * 3 + b] += sumGG[i] * row[a] * row[b] }
            }
        }
        if opt.keepTilt, let c = solveLinearSystem(ata, atb, n: 3) {
            for i in 0..<n where sumGG[i] > 0 { h[i] -= c[0] + c[1] * feats[i].a + c[2] * feats[i].b }
        } else if ata[0] > 0 {
            let mean = atb[0] / ata[0]
            for i in 0..<n where sumGG[i] > 0 { h[i] -= mean }
        }
    }
    var height = h
    var obs: [[(g: Vec2, r: Vec2)]] = Array(repeating: [], count: n)
    for v in views {
        var sq = 0.0
        for p in v.pairs {
            guard let q = v.k.project(v.worldToCamera.transformPoint(base[p.i])) else { continue }
            let r = Vec2(p.at.x - q.x, p.at.y - q.y)
            obs[p.i].append((Vec2(0, 0), r))
            sq += r.x * r.x + r.y * r.y
        }
        let was = others[v.si].worldToCamera.inverseRigid, now = v.worldToCamera.inverseRigid
        let turned = was.r.transposed * now.r
        let angle = acos(max(-1, min(1, (turned.m00 + turned.m11 + turned.m22 - 1) / 2))) * 180 / Double.pi
        log?(String(format: "parallax: photo %d, %.1f mm away by tracking, %.1f mm by the print (moved %.1f mm, turned %.2f°): %d of %d patches found, %.2f px RMS left",
                    v.si, baselines[v.si] * 1000, (now.t - eye).length * 1000, (now.t - was.t).length * 1000, angle,
                    v.pairs.count, n, (sq / Double(max(1, v.pairs.count))).squareRoot() * pixelScale))
    }

    // MARK: heights
    var leftover: [Double] = []
    for i in 0..<n where sumGG[i] > 0 {
        for o in obs[i] { leftover.append(abs(o.r.x)); leftover.append(abs(o.r.y)) }
    }
    guard leftover.count >= 20 else { return giveUp("no matches") }
    let noise = max(0.03, 1.4826 * median(leftover))
    var keep: [Int] = []
    var sigma = [Double](repeating: 0, count: n)
    for i in 0..<n where sumGG[i] > 0 {
        var worst = 0.0
        for o in obs[i] {
            worst = max(worst, (o.r.x * o.r.x + o.r.y * o.r.y).squareRoot())
        }
        guard worst <= 4 * noise + 0.1, abs(height[i]) <= opt.maxChange else { continue }
        sigma[i] = noise / sumGG[i].squareRoot()
        keep.append(i)
    }
    report.kept = keep.count
    report.matchNoisePixels = (noise * pixelScale * 100).rounded() / 100
    guard keep.count >= opt.minFeatures else { return giveUp("too few patches agree between photos (\(keep.count))") }
    let typical = median(keep.map { sigma[$0] })
    report.heightSigmaMM = (typical * 100_000).rounded() / 100
    guard typical <= opt.maxHeightSigma else {
        return giveUp(String(format: "heights known only to %.1f mm; the phone must move more", typical * 1000))
    }

    // The overall plane stays depth's: take the best plane out of the corrections.
    do {
        var ata = [Double](repeating: 0, count: 9), atb = [Double](repeating: 0, count: 3)
        for i in keep {
            let w = 1 / max(sigma[i] * sigma[i], 4e-8)
            let row = [1, feats[i].a, feats[i].b]
            for a in 0..<3 {
                atb[a] += w * row[a] * height[i]
                for b in 0..<3 { ata[a * 3 + b] += w * row[a] * row[b] }
            }
        }
        if opt.keepTilt, let c = solveLinearSystem(ata, atb, n: 3) {
            for i in keep { height[i] -= c[0] + c[1] * feats[i].a + c[2] * feats[i].b }
        } else if ata[0] > 0 {
            let mean = atb[0] / ata[0]
            for i in keep { height[i] -= mean }
        }
    }

    // A patch's height belongs where its line of sight meets the paper at that height, not
    // where it met depth's surface: seen at a slant, the two lie millimetres apart.
    for i in keep {
        if let p = hit(Double(feats[i].u), Double(feats[i].v), height[i]) { feats[i].a = p.x; feats[i].b = p.y }
    }

    // MARK: a sheet through the heights
    // Unknowns in millimetres. Data: bilinear reads at the patches. Smoothness: second
    // differences, squared when small and in proportion when large.
    let N = nx * ny
    struct Tap { var k: (Int, Int, Int, Int); var w: (Double, Double, Double, Double); var h: Double; var s: Double }
    var taps: [Tap] = []
    for i in keep {
        let x = max(0, min(Double(nx - 1) - 1e-9, (feats[i].a - zd.a0) / cell))
        let y = max(0, min(Double(ny - 1) - 1e-9, (feats[i].b - zd.b0) / cell))
        let ci = Int(x), cj = Int(y)
        let tx = x - Double(ci), ty = y - Double(cj)
        taps.append(Tap(k: (cj * nx + ci, cj * nx + ci + 1, (cj + 1) * nx + ci, (cj + 1) * nx + ci + 1),
                        w: ((1 - tx) * (1 - ty), tx * (1 - ty), (1 - tx) * ty, tx * ty),
                        h: height[i] * 1000, s: max(0.2, sigma[i] * 1000)))
    }
    struct Bend { var k: [Int]; var c: [Double] }
    var bends: [Bend] = []
    for j in 0..<ny {
        for i in 0..<nx {
            let k = j * nx + i
            if i > 0, i < nx - 1 { bends.append(Bend(k: [k - 1, k, k + 1], c: [1, -2, 1])) }
            if j > 0, j < ny - 1 { bends.append(Bend(k: [k - nx, k, k + nx], c: [1, -2, 1])) }
            if i < nx - 1, j < ny - 1 {
                bends.append(Bend(k: [k, k + 1, k + nx, k + nx + 1], c: [1.4142, -1.4142, -1.4142, 1.4142]))
            }
        }
    }
    let tau = opt.bendScale * 1000
    var tapW = taps.map { 1 / ($0.s * $0.s) }
    var bendW = [Double](repeating: 1 / (tau * tau), count: bends.count)
    let hold = 1e-6
    var x = [Double](repeating: 0, count: N)
    func apply(_ v: [Double]) -> [Double] {
        var out = [Double](repeating: 0, count: N)
        for (t, w) in zip(taps, tapW) {
            let r = (t.w.0 * v[t.k.0] + t.w.1 * v[t.k.1] + t.w.2 * v[t.k.2] + t.w.3 * v[t.k.3]) * w
            out[t.k.0] += t.w.0 * r; out[t.k.1] += t.w.1 * r; out[t.k.2] += t.w.2 * r; out[t.k.3] += t.w.3 * r
        }
        for (b, w) in zip(bends, bendW) {
            var r = 0.0
            for q in 0..<b.k.count { r += b.c[q] * v[b.k[q]] }
            r *= w
            for q in 0..<b.k.count { out[b.k[q]] += b.c[q] * r }
        }
        for k in 0..<N { out[k] += hold * v[k] }
        return out
    }
    for round in 0..<opt.sheetRounds {
        var rhs = [Double](repeating: 0, count: N)
        for (t, w) in zip(taps, tapW) {
            let r = t.h * w
            rhs[t.k.0] += t.w.0 * r; rhs[t.k.1] += t.w.1 * r; rhs[t.k.2] += t.w.2 * r; rhs[t.k.3] += t.w.3 * r
        }
        // Conjugate gradients from the last answer.
        var r = rhs
        let ax = apply(x)
        for k in 0..<N { r[k] -= ax[k] }
        var p = r
        var rr = 0.0
        for k in 0..<N { rr += r[k] * r[k] }
        let stop = rr * 1e-10
        for _ in 0..<(round == opt.sheetRounds - 1 ? 300 : 150) {
            if rr <= stop || rr < 1e-20 { break }
            let ap = apply(p)
            var pap = 0.0
            for k in 0..<N { pap += p[k] * ap[k] }
            guard pap > 0 else { break }
            let alpha = rr / pap
            var next = 0.0
            for k in 0..<N { x[k] += alpha * p[k]; r[k] -= alpha * ap[k]; next += r[k] * r[k] }
            let beta = next / rr
            rr = next
            for k in 0..<N { p[k] = r[k] + beta * p[k] }
        }
        // New weights.
        for (q, t) in taps.enumerated() {
            let e = abs(t.w.0 * x[t.k.0] + t.w.1 * x[t.k.1] + t.w.2 * x[t.k.2] + t.w.3 * x[t.k.3] - t.h) / t.s
            tapW[q] = (e <= 2.5 ? 1 : 2.5 / e) / (t.s * t.s)
        }
        for (q, b) in bends.enumerated() {
            var d = 0.0
            for m in 0..<b.k.count { d += b.c[m] * x[b.k[m]] }
            let e = abs(d) / tau
            // In proportion at first; once the sheet has taken shape a large bend costs a
            // fixed amount, so a crease is not spread over its neighbours.
            bendW[q] = (round < 2 || !opt.sharpCreases ? (e <= 1 ? 1 : 1 / e) : 1 / (1 + e * e)) / (tau * tau)
        }
    }

    // Keep the sheet to where patches were: full within three cells of one, fading out.
    var near = [Double](repeating: 0, count: N)
    for t in taps { near[t.k.0] = 1; near[t.k.1] = 1; near[t.k.2] = 1; near[t.k.3] = 1 }
    func spread(_ v: [Double], grow: Bool) -> [Double] {
        var out = v
        for j in 0..<ny {
            for i in 0..<nx {
                var m = v[j * nx + i], s = 0.0, c = 0.0
                for dj in -1...1 {
                    for di in -1...1 {
                        let ii = i + di, jj = j + dj
                        guard ii >= 0, jj >= 0, ii < nx, jj < ny else { continue }
                        m = max(m, v[jj * nx + ii]); s += v[jj * nx + ii]; c += 1
                    }
                }
                out[j * nx + i] = grow ? m : s / c
            }
        }
        return out
    }
    for _ in 0..<5 { near = spread(near, grow: true) }
    for _ in 0..<3 { near = spread(near, grow: false) }
    // Only the detail: what is left of the sheet once its own blur is taken away. The
    // broad lie of the page stays depth's, because the size of broad relief read from
    // parallax rests on knowing the distance between photos to a few percent, and neither
    // tracking nor the print gives that over a hand's few centimetres.
    if opt.detail > 0 {
        let r = max(1, Int((opt.detail / cell).rounded()))
        func box(_ v: [Double]) -> [Double] {
            var mid = [Double](repeating: 0, count: N), out = [Double](repeating: 0, count: N)
            for j in 0..<ny {
                for i in 0..<nx {
                    var s = 0.0
                    for d in -r...r { s += v[j * nx + max(0, min(nx - 1, i + d))] }
                    mid[j * nx + i] = s / Double(2 * r + 1)
                }
            }
            for j in 0..<ny {
                for i in 0..<nx {
                    var s = 0.0
                    for d in -r...r { s += mid[max(0, min(ny - 1, j + d)) * nx + i] }
                    out[j * nx + i] = s / Double(2 * r + 1)
                }
            }
            return out
        }
        // Blur of the sheet over where it is known, so that its edge does not count as detail.
        var num = [Double](repeating: 0, count: N)
        for k in 0..<N { num[k] = x[k] * near[k] }
        var den = near
        for _ in 0..<3 { num = box(num); den = box(den) }
        for k in 0..<N where den[k] > 1e-6 { x[k] -= num[k] / den[k] }
    }
    let cap = opt.maxChange
    var delta = PlaneGrid(a0: zd.a0, b0: zd.b0, cell: cell, nx: nx, ny: ny, v: [Double](repeating: 0, count: N))
    for k in 0..<N {
        // Small corrections are as likely the lens as the paper: none under `floor`, all
        // of it from three times that.
        let d = opt.gain * x[k] / 1000
        let u = opt.floor > 0 ? max(0, min(1, (abs(d) - opt.floor) / (2 * opt.floor))) : 1
        let kept = d * u * u * (3 - 2 * u)
        delta.v[k] = max(-cap, min(cap, kept * near[k]))
    }
    // How much longer the relief makes the surface, along each axis, where the sheet is known;
    // the heights are scaled down until that is within budget.
    func grid0(_ c: Int) -> (Double, Double) { (zd.a0 + Double(c % nx) * cell, zd.b0 + Double(c / nx) * cell) }
    func lengthGain(_ k: Double) -> (Double, Double) {
        var with = [0.0, 0.0], without = [0.0, 0.0]
        for j in 0..<ny {
            for i in 0..<nx {
                let c = j * nx + i
                guard near[c] >= 0.999 else { continue }
                for (axis, cc) in [(0, i + 1 < nx ? c + 1 : -1), (1, j + 1 < ny ? c + nx : -1)] where cc >= 0 && near[cc] >= 0.999 {
                    let dz0 = zd.v[cc] - zd.v[c], dz1 = dz0 + k * (delta.v[cc] - delta.v[c])
                    without[axis] += (cell * cell + dz0 * dz0).squareRoot()
                    with[axis] += (cell * cell + dz1 * dz1).squareRoot()
                }
            }
        }
        guard without[0] > 0, without[1] > 0 else { return (0, 0) }
        return ((with[0] / without[0] - 1) * 100, (with[1] / without[1] - 1) * 100)
    }
    let full = lengthGain(1)
    report.lengthGainPercent = [(full.0 * 1000).rounded() / 1000, (full.1 * 1000).rounded() / 1000]
    var scale = 1.0
    if opt.maxLengthGain > 0, max(full.0, full.1) > opt.maxLengthGain {
        var lo = 0.0, hi = 1.0
        for _ in 0..<20 {
            let mid = (lo + hi) / 2
            let g = lengthGain(mid)
            if max(g.0, g.1) > opt.maxLengthGain { hi = mid } else { lo = mid }
        }
        scale = lo
        for c in 0..<delta.v.count { delta.v[c] *= scale }
    }
    report.heightScale = (scale * 1000).rounded() / 1000
    // No strip of the page is drawn much wider than depth's own surface draws it. The
    // relief's paper is spread over centimetres; a correction that steps a few
    // millimetres between neighbouring cells draws the print over the step taller, which
    // no photo showed (on a sweep it drew one line of text a third taller). Where a
    // strip, `stripWidth` wide, would come out more than `maxStripStretch` longer, the
    // heights about it are scaled down until it does not.
    let span = max(1, Int((opt.stripWidth / cell).rounded())), wide = Double(span) * cell
    func stripStretch(_ c: Int, _ cc: Int) -> Double {
        let dz0 = zd.v[cc] - zd.v[c], dz1 = dz0 + (delta.v[cc] - delta.v[c])
        return (wide * wide + dz1 * dz1).squareRoot() / (wide * wide + dz0 * dz0).squareRoot() - 1
    }
    func worstStrip() -> (Double, Int) {
        var worst = 0.0, at = 0
        for j in 0..<ny {
            for i in 0..<nx {
                let c = j * nx + i
                for cc in [i + span < nx ? c + span : -1, j + span < ny ? c + span * nx : -1] where cc >= 0 {
                    let e = stripStretch(c, cc)
                    if e > worst { worst = e; at = c }
                }
            }
        }
        return (worst, at)
    }
    let most = opt.maxStripStretch
    let before = worstStrip()
    report.stripStretchPercent = (before.0 * 1000).rounded() / 10
    if most <= 0 || before.0 <= most {
        let wa = grid0(before.1)
        log?(String(format: "parallax: the relief draws no strip of the page more than %.1f%% longer than depth does (at (%.0f, %.0f) mm)", before.0 * 100, wa.0 * 1000, wa.1 * 1000))
    }
    if most > 0, before.0 > most {
        // Each node's share is the least its strips allow, spread to its neighbours and
        // smoothed so that the scaling makes no step of its own; again until within.
        let full = delta.v
        var share = [Double](repeating: 1, count: N)
        for _ in 0..<6 {
            var allow = share
            for j in 0..<ny {
                for i in 0..<nx {
                    let c = j * nx + i
                    for cc in [i + span < nx ? c + span : -1, j + span < ny ? c + span * nx : -1] where cc >= 0 {
                        guard stripStretch(c, cc) > most else { continue }
                        // The largest k for which this strip, at k times its heights, is within.
                        var lo = 0.0, hi = 1.0
                        for _ in 0..<16 {
                            let mid = (lo + hi) / 2
                            let dz0 = zd.v[cc] - zd.v[c], dz1 = dz0 + mid * (delta.v[cc] - delta.v[c])
                            let e = (wide * wide + dz1 * dz1).squareRoot() / (wide * wide + dz0 * dz0).squareRoot() - 1
                            if e > most { hi = mid } else { lo = mid }
                        }
                        allow[c] = min(allow[c], share[c] * lo); allow[cc] = min(allow[cc], share[cc] * lo)
                    }
                }
            }
            var m = allow
            for _ in 0..<2 {
                var out = m
                for j in 0..<ny {
                    for i in 0..<nx {
                        var v = m[j * nx + i]
                        for dj in -1...1 { for di in -1...1 {
                            let ii = i + di, jj = j + dj
                            if ii >= 0, jj >= 0, ii < nx, jj < ny { v = min(v, m[jj * nx + ii]) }
                        } }
                        out[j * nx + i] = v
                    }
                }
                m = out
            }
            share = spread(m, grow: false)
            for k in 0..<N { share[k] = min(share[k], allow[k]); delta.v[k] = full[k] * share[k] }
            if worstStrip().0 <= most * 1.01 { break }
        }
        let after = worstStrip()
        let held = share.filter { $0 < 0.999 }.count
        let wa = grid0(before.1)
        log?(String(format: "parallax: a strip of the page at (%.0f, %.0f) mm would be drawn %.0f%% longer than depth draws it; the heights about %d of %d cells are scaled down, to %.0f%% at most",
                    wa.0 * 1000, wa.1 * 1000, before.0 * 100, held, N, after.0 * 100))
        report.stripStretchPercent = (after.0 * 1000).rounded() / 10
    }
    var field = ReliefField(frame: frame, grid: delta, base: zd)
    // The patches themselves, for whoever needs more than the smooth sheet holds.
    for i in keep {
        guard let q = hit(Double(feats[i].u), Double(feats[i].v), height[i]) else { continue }
        let wide = (feats[i].wu - feats[i].world).length * Double(2 * P + 1)
        field.patches.append(ReliefPatch(at: frame.toWorld(Vec3(q.x, q.y, zd.at(q.x, q.y) + height[i])), height: height[i], sigma: sigma[i], width: wide))
    }
    field.namesHeights = others.count >= 2 && (baselines.max() ?? 0) >= opt.witnessBaseline

    var sq = 0.0, worst = 0.0
    for q in local {
        let d = delta.at(q.x, q.y)
        sq += d * d; worst = max(worst, abs(d))
    }
    report.used = true
    report.changeRmsMM = ((sq / Double(local.count)).squareRoot() * 100_000).rounded() / 100
    report.changeMaxMM = (worst * 100_000).rounded() / 100
    report.seconds = ((ProcessInfo.processInfo.systemUptime - t0) * 1000).rounded() / 1000
    return (field, report)
}
