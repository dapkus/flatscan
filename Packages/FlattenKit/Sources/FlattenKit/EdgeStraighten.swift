import Foundation

// Limits named by cleanup row 16 (docs/STAGES.md). Each value is the literal that stood in the code, in the
// type the code gave it, and the code was not changed otherwise. The comment after a constant gives its unit or
// share where that is known; where there is none, unit, bin and source were not recorded. Grouped by the
// function that uses them; the header names the first.
// smoothedRow
private let sigmaLimit1: Double = 0.3
private let sigmaFactor2: Double = 3
// makeEdgeShiftTable
private let makeEdgeShiftTableValue3: Double = 3
private let cOffset4: Double = 0.7
// outlineRunsOffPhoto
private let ppmFactor7: Double = 0.002
// notPaperInsideEdge
private let ppmFactor8: Double = 0.00025
private let nLimit7: Int = 8
private let countLimit8: Int = 8
// printAlongSide
private let ppmFactor9: Double = 0.00025
private let ppmFactor10: Double = 0.003
private let lengthLimit11: Double = 4
private let ppmFactor13: Double = 0.0005
private let halfOffset13: Double = 0.01
private let halfOffset14: Double = 0.01
private let countLimit22: Int = 8
private let printAlongSideLimit16: Double = 6
private let bestLimit17: Double = 0.7
private let countLimit23: Int = 8
private let countLimit25: Int = 8
// straightnessMM
private let worstFactor20: Double = 1000
// planEdgeStraightening
private let countLimit26: Int = 4
private let countLimit27: Int = 4
private let countLimit29: Int = 9
private let widthLimit24: Double = 4
private let heightLimit25: Double = 4
private let nLimit26: Int = 12
private let countLimit31: Int = 8
private let countLimit32: Int = 8
private let falloffOffset29: Double = 0.002
private let nearValue30: Double = 0.003
private let planEdgeStraighteningValue31: Double = 0.04
private let ppmFactor32: Double = 1000
private let ppmFactor33: Double = 1000
private let ppmFactor36: Double = 1000
private let ppmFactor37: Double = 1000
private let ppmFactor38: Double = 1000

// Straight sides for the flattened page.
//
// The trim (Trim.swift) cuts the picture along the paper's edge as it was found, so
// whatever error is left in the unfolding shows as a wavy outline: a fraction of a
// millimetre on a cleanly folded page, a few millimetres on a crumpled one. An unrolled
// sheet is a rectangle. When the page is squared, the trimmed edge of each side is
// therefore moved onto the picture's own straight side, by a shift across that side
// that fades to nothing a little way into the page.
//
// The edge's wander (a nick, the trim's own jitter, a few millimetres of wave) is the
// edge's alone: print 12 to 24 mm in does not follow it, so its shift is gone `falloff`
// into the page. (Carrying a side's broad wander further in was tried and did not pay;
// see docs/HISTORY.md.) Print is the judge: where print runs along a side where the
// shift reaches (text lines, a rule, a margin), it must come out as straight as it was
// or straighter, or the side is left as it is. So:
//
//   · the shift is gone `falloff` into the page (12 mm) and moves the edge by at most
//     `maxMove`;
//   · a side whose edge the trim did not see, or past which paper was kept (a curled
//     corner), is left as it is;
//   · a page the photo does not hold whole is left as it is: where the photo ends at
//     the outline, the outline is not the paper's edge;
//   · where anything but bare paper shows just inside the trimmed edge (table the trim
//     left at a notch or a torn or curled bit, a shadow, print running to the edge), the
//     edge there says nothing about where the paper is: the side's shift is carried
//     across that stretch from either side of it, so what lies there moves with its
//     neighbours and is not spread along the side. A band along the whole side (the
//     paper's own darker rim, its shadow) is not such a thing. A side mostly held is
//     left as it is.
//
// Nothing is cut and nothing is made up: the picture is resampled once, in the same
// pass that squares it, reading each pixel from a little further in or out.

public struct EdgeStraightenOptions {
    // MARK: Switches: an on/off for a rule (1)
    /// Print running along a side where the shift reaches (from 3 mm in) must not come
    /// out less straight: the side is left as it is when it would. `printSlack`,
    /// meters, is what counts as no worse; `printCover` the share of the side the print
    /// must be read along for the check to speak.
    public var printCheck = true
    // MARK: Weights: limits and terms of a score or an energy (12)
    /// No place on the edge is moved further than this, meters.
    public var maxMove = 0.0025
    /// The shift fades to nothing this far into the page, meters.
    public var falloff = 0.012
    /// A side on which fewer stations than this share saw the paper's edge is left.
    public var minFoundShare = 0.75
    /// A side that wanders less than this, RMS, is left: there is nothing to gain, meters.
    public var minWander = 0.00025
    public var printSlack = 0.00003
    public var printCover = 0.3
    /// The page is left alone when, along any side, more than this share of what lies
    /// just outside the trimmed edge is beyond the photo.
    public var offPhotoShare = 0.2
    /// A station is held when anything but bare paper shows this close inside its
    /// trimmed edge, at two samples or more (meters; the most the edge moves, and a
    /// little more).
    public var tableLook = 0.003
    /// ... except a band along the whole side this close to the edge (the paper's own
    /// darker rim or its shadow), which moves with the edge as one, meters.
    public var rim = 0.0015
    /// ... nor are this many stations either side of such a one.
    public var holdAround = 5
    /// A side with more than this share of its stations in doubt is not moved at all,
    /// nor one with less than `keepShare` of them left once those and their neighbours
    /// are set aside: too little of its edge is left to say where it lies.
    public var holdShare = 0.3
    public var keepShare = 0.4
    // MARK: Method: a step size, a count or a grid of the arithmetic (3)
    /// The edge's wander is smoothed over this before use, meters: a nick or a torn
    /// notch is not chased.
    public var smooth = 0.002
    /// The smoothing grows by this much per meter of depth into the page.
    public var spread = 0.5
    /// The shifts are kept on a grid this fine, meters.
    public var cell = 0.001
    public init() {}
}

/// What the step did.
public struct EdgeStraightenReport: Codable, Equatable {
    public var applied = false
    /// Sides that were moved.
    public var sides = 0
    /// How far the moved sides strayed from straight before, RMS, and what the limits
    /// left of it, mm.
    public var wanderMM = 0.0
    public var leftMM = 0.0
    /// The largest shift made, mm. After the step the layout places a point near the
    /// edge to within this, no closer.
    public var peakMoveMM = 0.0
    /// The same over every side whose edge was seen clearly and has no paper kept past
    /// it, moved or not, mm: how far the page's outline strays from straight, before and
    /// after the step.
    public var outlineMM = 0.0
    public var outlineLeftMM = 0.0
    /// Stations left where they were because something other than bare paper shows
    /// just inside the edge.
    public var heldStations = 0
    /// Each side of the picture (top, right, bottom, left): how far its trimmed edge
    /// strays from its own best straight line, at most, before the step and after, mm;
    /// -1 where the side's edge was not measured.
    public var sideStraightMM = [-1.0, -1.0, -1.0, -1.0]
    public var sideStraightLeftMM = [-1.0, -1.0, -1.0, -1.0]
    /// Sides along which print running a little way in was read; of them, those on
    /// which the shift was kept to the edge (always 0 since the broad part was removed;
    /// kept so that flatten.json keeps its shape) and those left as they were (moving
    /// them made the print less straight).
    /// The print's wander about its best line, RMS over those sides, before and after, mm.
    public var printSides = 0
    public var printShortened = 0
    public var printHeld = 0
    public var printMM = 0.0
    public var printLeftMM = 0.0
    public var why = ""
}

/// The shift across one side of the picture, on a coarse grid: row r lies r cells into
/// the page, column c lies c cells along the side. Pixels.
struct EdgeShiftTable {
    var cols = 0
    var rows = 0
    var cell = 1.0
    var values: [Double] = []

    func shift(along: Double, depth: Double) -> Double {
        guard cols > 0, rows > 1 else { return 0 }
        let fr = max(0, depth) / cell
        if fr >= Double(rows - 1) { return 0 }
        let fc = min(Double(cols - 1), max(0, along / cell))
        let r0 = Int(fr), c0 = min(cols - 1, Int(fc))
        let c1 = min(cols - 1, c0 + 1)
        let ar = fr - Double(r0), ac = fc - Double(c0)
        let a = values[r0 * cols + c0] * (1 - ac) + values[r0 * cols + c1] * ac
        let b = values[(r0 + 1) * cols + c0] * (1 - ac) + values[(r0 + 1) * cols + c1] * ac
        return a * (1 - ar) + b * ar
    }
}

/// The shifts for all four sides of the page's rectangle in the finished picture.
struct EdgeShiftField {
    var left = 0.0, top = 0.0, right = 0.0, bottom = 0.0
    /// Pixels: further than this from every side nothing moves.
    var reach = 0.0
    var topTable = EdgeShiftTable()
    var rightTable = EdgeShiftTable()
    var bottomTable = EdgeShiftTable()
    var leftTable = EdgeShiftTable()

    /// Where the finished picture's pixel (x, y) is read from, in the squared picture.
    func source(_ x: Double, _ y: Double) -> (x: Double, y: Double) {
        var sx = x, sy = y
        let dt = y - top, db = bottom - y, dl = x - left, dr = right - x
        if dt < reach { sy += topTable.shift(along: x - left, depth: dt) }
        if db < reach { sy -= bottomTable.shift(along: x - left, depth: db) }
        if dl < reach { sx += leftTable.shift(along: y - top, depth: dl) }
        if dr < reach { sx -= rightTable.shift(along: y - top, depth: dr) }
        return (sx, sy)
    }
}

/// A row of numbers smoothed by a bell curve `sigma` entries wide; the ends are held.
func smoothedRow(_ v: [Double], sigma: Double) -> [Double] {
    let n = v.count
    guard n > 1, sigma > sigmaLimit1 else { return v }
    let r = Int((sigma * sigmaFactor2).rounded(.up))
    var kernel = [Double](repeating: 0, count: 2 * r + 1)
    var sum = 0.0
    for k in -r...r {
        let w = exp(-0.5 * Double(k * k) / (sigma * sigma))
        kernel[k + r] = w
        sum += w
    }
    var out = [Double](repeating: 0, count: n)
    for i in 0..<n {
        var acc = 0.0
        for k in -r...r {
            let j = min(n - 1, max(0, i + k))
            acc += v[j] * kernel[k + r]
        }
        out[i] = acc / sum
    }
    return out
}

/// The table for one side. `wander` is the trimmed edge as it would lie in the finished
/// picture: places along the side and how deep inside the side the edge is there
/// (negative: outside), pixels. `length` is the side's length in pixels.
func makeEdgeShiftTable(wander: [(along: Double, depth: Double)], length: Double, pixelsPerMeter ppm: Double,
                        options o: EdgeStraightenOptions) -> EdgeShiftTable {
    var table = EdgeShiftTable()
    let pairs = wander.sorted { $0.along < $1.along }
    guard pairs.count >= 2, length > 1, ppm > 0 else { return table }
    let cell = max(1, o.cell * ppm)
    let cols = Int((length / cell).rounded(.up)) + 1
    let reach = max(cell, o.falloff * ppm)
    let rows = Int((reach / cell).rounded(.up)) + 2
    let most = max(0, o.maxMove * ppm)
    // The edge's place at each column, between the stations either side; the ends hold.
    var profile = [Double](repeating: 0, count: cols)
    var k = 0
    for c in 0..<cols {
        let x = Double(c) * cell
        while k + 1 < pairs.count - 1, pairs[k + 1].along < x { k += 1 }
        let a = pairs[k], b = pairs[k + 1]
        var v = a.depth
        if x >= b.along {
            v = b.depth
        } else if x > a.along, b.along > a.along {
            v = a.depth + (b.depth - a.depth) * (x - a.along) / (b.along - a.along)
        }
        profile[c] = v
    }
    let fine = (0..<cols).map { max(-most, min(most, profile[$0])) }
    var values = [Double](repeating: 0, count: rows * cols)
    for r in 0..<(rows - 1) {
        let depth = Double(r) * cell
        let t = max(0, 1 - depth / reach)
        let weight = t * t * (makeEdgeShiftTableValue3 - 2 * t)
        if weight > 0 {
            let sigma = (o.smooth * ppm * o.smooth * ppm + o.spread * depth * o.spread * depth).squareRoot() / cell
            let row = smoothedRow(fine, sigma: sigma)
            for c in 0..<cols { values[r * cols + c] = row[c] * weight }
        }
    }
    // Never fold the picture: where a pixel is read from must move inwards with depth.
    for r in 1..<(rows - 1) {
        for c in 0..<cols {
            values[r * cols + c] = max(values[r * cols + c], values[(r - 1) * cols + c] - cOffset4 * cell)
        }
    }
    table.cols = cols; table.rows = rows; table.cell = cell; table.values = values
    return table
}

/// True when the photo ends at the page's outline on some side: just outside the
/// trimmed edge the working picture shows `background` (what the photo does not cover)
/// or ends, at more than `share` of the side's stations. The sheet then runs on past
/// the photo and the outline there is not the paper's edge.
func outlineRunsOffPhoto(_ image: RGB8Image, trim: PageTrim, background: (UInt8, UInt8, UInt8),
                         pixelsPerMeter ppm: Double, share: Double) -> Bool {
    let out = ppmFactor7 * ppm
    for s in trim.sides {
        let n = s.offsets.count
        guard n > 0 else { continue }
        var off = 0
        for j in 0..<n {
            let u = Double(j) * s.spacing, v = s.offsets[j] + out
            let x = Int((s.a.x + s.d.x * u + s.n.x * v).rounded()), y = Int((s.a.y + s.d.y * u + s.n.y * v).rounded())
            if x < 0 || y < 0 || x >= image.width || y >= image.height {
                off += 1
            } else if image.pixel(x, y) == background {
                off += 1
            }
        }
        if Double(off) > share * Double(n) { return true }
    }
    return false
}

/// For each side of `trim`, the stations at which something other than bare paper shows
/// just inside the trimmed edge, within `look` pixels: table the trim left (a notch at a
/// fold, a torn or curled bit), a shadow, or print running to the edge. A sample is not
/// paper when it is much darker than the side's paper, or much more coloured. Read on
/// the working picture before its light is evened.
///
/// A band that runs along the whole side within `rim` pixels of the edge (the paper's
/// own darker rim, its shadow, a hair of table the trim kept all along) is not counted:
/// it moves with the edge as one, so moving the side does not spread it. A band is a
/// depth at which more than half the side's stations read other than paper.
func notPaperInsideEdge(_ image: RGB8Image, trim: PageTrim, look: Double, rim: Double = 0,
                        pixelsPerMeter ppm: Double) -> [[Bool]] {
    let step = max(0.5, ppmFactor8 * ppm)
    let depths = Int((look / step).rounded(.down))
    return trim.sides.map { s in
        let n = s.offsets.count
        guard n >= nLimit7, depths >= 1 else { return [Bool](repeating: false, count: n) }
        func at(_ j: Int, _ v: Double) -> (Double, Double, Double)? {
            let u = Double(j) * s.spacing
            let x = Int((s.a.x + s.d.x * u + s.n.x * v).rounded()), y = Int((s.a.y + s.d.y * u + s.n.y * v).rounded())
            guard x >= 0, y >= 0, x < image.width, y < image.height else { return nil }
            let c = image.pixel(x, y)
            return (Double(c.0), Double(c.1), Double(c.2))
        }
        // The side's paper: the brighter part of what lies 4 to 6 mm inside the edge.
        var lums: [Double] = [], tints: [Double] = []
        for j in 0..<n {
            for v in [0.004, 0.005, 0.006] {
                if let c = at(j, s.offsets[j] - v * ppm) {
                    lums.append(c.0 + c.1 + c.2); tints.append(max(c.0, c.1, c.2) - min(c.0, c.1, c.2))
                }
            }
        }
        guard lums.count >= countLimit8 else { return [Bool](repeating: false, count: n) }
        lums.sort(); tints.sort()
        let paperL = lums[lums.count * 3 / 4], paperTint = tints[tints.count / 2]
        // Row k of `odd` is the sample (k + 1) steps in from the edge.
        var odd = [[Bool]](repeating: [Bool](repeating: false, count: depths), count: n)
        var perDepth = [Int](repeating: 0, count: depths)
        for j in 0..<n {
            for k in 0..<depths {
                guard let c = at(j, s.offsets[j] - Double(k + 1) * step) else { continue }
                let l = c.0 + c.1 + c.2, tint = max(c.0, c.1, c.2) - min(c.0, c.1, c.2)
                if PaperModel.notPaperInsideEdge(l: l, tint: tint, paperL: paperL, paperTint: paperTint) { odd[j][k] = true; perDepth[k] += 1 }
            }
        }
        var band = [Bool](repeating: false, count: depths)
        for k in 0..<depths where Double(k + 1) * step <= rim && 2 * perDepth[k] > n { band[k] = true }
        return odd.map { row in (0..<depths).filter { row[$0] && !band[$0] }.count >= 2 }
    }
}

/// Print that runs along a side, a little way in (lines of text, a rule, a margin's
/// edge, rows of a pattern): how its depth wanders along the side. The band from `near`
/// to `far` inside the side's straight line is read in windows `window` wide, `step`
/// apart; each window's profile across the band is lined up with the side's typical
/// profile. Windows that do not match it well (blank paper, print that does not run
/// along the side, such as speckle or a picture) are left out. Each result is a place
/// along the side, working pixels, and the print's depth from the line there; nil when
/// the band holds no such print.
struct PrintAlongSide {
    var along: [Double] = []
    var depth: [Double] = []
    /// Windows read in all.
    var windows = 0
}

func printAlongSide(_ image: RGB8Image, side s: TrimSide, pixelsPerMeter ppm: Double, near: Double = 0.005,
                    far: Double = 0.04, window: Double = 0.006, step: Double = 0.002) -> PrintAlongSide? {
    let dv = max(0.5, ppmFactor9 * ppm)
    let d0 = near * ppm, d1 = far * ppm
    let count = Int(((d1 - d0) / dv).rounded(.down)) + 1
    let lag = Int((ppmFactor10 * ppm / dv).rounded())
    guard count > 2 * lag + 8, s.length > lengthLimit11 * window * ppm else { return nil }
    let half = window * ppm / 2, du = max(0.5, ppmFactor13 * ppm)
    var centres: [Double] = []
    var u = half + halfOffset13 * ppm
    while u < s.length - half - halfOffset14 * ppm { centres.append(u); u += step * ppm }
    guard centres.count >= countLimit22 else { return nil }
    // Each window's mean brightness at each depth.
    var profiles: [[Double]] = []
    var usable: [Bool] = []
    for c in centres {
        var row = [Double](repeating: 0, count: count)
        var ok = true
        for k in 0..<count {
            let v = -(d0 + Double(k) * dv)
            var sum = 0.0, n = 0.0
            var w = c - half
            while w <= c + half {
                if let q = image.sample(x: s.a.x + s.d.x * w + s.n.x * v, y: s.a.y + s.d.y * w + s.n.y * v) {
                    sum += q.0 + q.1 + q.2; n += 1
                }
                w += du
            }
            if n == 0 { ok = false; break }
            row[k] = sum / n
        }
        profiles.append(row); usable.append(ok)
    }
    // The side's typical profile, and each window's best lag against it.
    func median(_ v: [Double]) -> Double { let s = v.sorted(); return s.isEmpty ? 0 : s[s.count / 2] }
    var reference = (0..<count).map { k in median(profiles.indices.filter { usable[$0] }.map { profiles[$0][k] }) }
    var out = PrintAlongSide()
    out.windows = centres.count
    for pass in 0..<2 {
        var lags = [Double?](repeating: nil, count: centres.count)
        let rMean = reference[lag..<(count - lag)].reduce(0, +) / Double(count - 2 * lag)
        let rDev = reference[lag..<(count - lag)].map { $0 - rMean }
        let rNorm = rDev.reduce(0) { $0 + $1 * $1 }.squareRoot()
        // Print shows as contrast: a reference with almost none says there is no print.
        guard rNorm / Double(rDev.count).squareRoot() > printAlongSideLimit16 else { return nil }
        for (i, row) in profiles.enumerated() where usable[i] {
            var scores = [Double](repeating: -1, count: 2 * lag + 1)
            for l in -lag...lag {
                let seg = row[(lag + l)..<(count - lag + l)]
                let m = seg.reduce(0, +) / Double(seg.count)
                var dot = 0.0, nn = 0.0
                for (k, x) in seg.enumerated() { dot += (x - m) * rDev[k]; nn += (x - m) * (x - m) }
                scores[l + lag] = nn > 0 ? dot / (nn.squareRoot() * rNorm) : -1
            }
            guard let best = scores.indices.max(by: { scores[$0] < scores[$1] }), scores[best] > bestLimit17,
                  best > 0, best < 2 * lag else { continue }
            let a = scores[best - 1], b = scores[best], c = scores[best + 1]
            let den = a - 2 * b + c
            let off = den < 0 ? 0.5 * (a - c) / den : 0
            lags[i] = (Double(best - lag) + off) * dv
        }
        if pass == 0 {
            // Line the windows up and take the typical profile again.
            var aligned: [[Double]] = []
            for (i, row) in profiles.enumerated() {
                guard let l = lags[i] else { continue }
                let shift = Int((l / dv).rounded())
                aligned.append((0..<count).map { row[min(count - 1, max(0, $0 + shift))] })
            }
            if aligned.count >= countLimit23 { reference = (0..<count).map { k in median(aligned.map { $0[k] }) } }
            continue
        }
        // The print's depth: where the typical profile is darkest, then each window's lag.
        let ink = (0..<count).map { max(0, (reference.max() ?? 0) - reference[$0]) }
        let inkSum = ink.reduce(0, +)
        let printDepth = d0 + (inkSum > 0 ? (0..<count).reduce(0.0) { $0 + Double($1) * dv * ink[$1] } / inkSum : 0)
        for (i, l) in lags.enumerated() {
            guard let l = l else { continue }
            out.along.append(centres[i]); out.depth.append(printDepth + l)
        }
    }
    return out.along.count >= countLimit25 ? out : nil
}

/// RMS and largest distance of points (along, depth) from their best straight line.
func wanderAboutLine(_ along: [Double], _ depth: [Double]) -> (rms: Double, most: Double) {
    let n = Double(along.count)
    guard along.count >= 2 else { return (0, 0) }
    let ma = along.reduce(0, +) / n, md = depth.reduce(0, +) / n
    var saa = 0.0, sad = 0.0
    for i in along.indices { saa += (along[i] - ma) * (along[i] - ma); sad += (along[i] - ma) * (depth[i] - md) }
    let b = saa > 0 ? sad / saa : 0
    var sq = 0.0, most = 0.0
    for i in along.indices { let r = depth[i] - md - b * (along[i] - ma); sq += r * r; most = max(most, abs(r)) }
    return ((sq / n).squareRoot(), most)
}

/// The farthest a side's trimmed edge (places along it and depths, pixels) lies from
/// its own best straight line, mm.
func straightnessMM(_ pts: [(along: Double, depth: Double)], pixelsPerMeter ppm: Double) -> Double {
    guard pts.count >= 2, ppm > 0 else { return -1 }
    let n = Double(pts.count)
    let ma = pts.reduce(0) { $0 + $1.along } / n, md = pts.reduce(0) { $0 + $1.depth } / n
    var saa = 0.0, sad = 0.0
    for p in pts { saa += (p.along - ma) * (p.along - ma); sad += (p.along - ma) * (p.depth - md) }
    let slope = saa > 0 ? sad / saa : 0
    let worst = pts.reduce(0.0) { max($0, abs($1.depth - md - slope * ($1.along - ma))) }
    return worst * worstFactor20 / ppm
}

/// Works out the shifts that put each trimmed side on the picture's straight side.
/// `toPicture` is the squaring map from the working picture to the finished one, and
/// `corners` are the page's four corners in the finished picture, in the order of the
/// trim's sides (side i runs from corner i to corner i + 1). The field is nil when no
/// side is to be moved; the report says why.
func planEdgeStraightening(trim: PageTrim, toPicture h: [Double], corners: [Vec2], pixelsPerMeter ppm: Double,
                           tableInside: [[Bool]] = [], image: RGB8Image? = nil,
                           options o: EdgeStraightenOptions) -> (field: EdgeShiftField?, report: EdgeStraightenReport) {
    var report = EdgeStraightenReport()
    guard trim.sides.count == countLimit26, corners.count == countLimit27, h.count == countLimit29, ppm > 0 else {
        report.why = "the page has no four sides"
        return (nil, report)
    }
    var field = EdgeShiftField()
    field.left = corners.map { $0.x }.min() ?? 0
    field.right = corners.map { $0.x }.max() ?? 0
    field.top = corners.map { $0.y }.min() ?? 0
    field.bottom = corners.map { $0.y }.max() ?? 0
    let cell = max(1, o.cell * ppm)
    field.reach = (Double(Int((max(cell, o.falloff * ppm) / cell).rounded(.up))) + 1) * cell
    let width = field.right - field.left, height = field.bottom - field.top
    guard width > widthLimit24 * field.reach, height > heightLimit25 * field.reach else {
        report.why = "the page is too small"
        return (nil, report)
    }
    var before = 0.0, after = 0.0, count = 0, peak = 0.0
    var allBefore = 0.0, allAfter = 0.0, allCount = 0
    var unseen = 0, kept = 0, heldSides = 0
    for (i, s) in trim.sides.enumerated() {
        let n = s.offsets.count
        guard n >= nLimit26 else { unseen += 1; continue }
        if Double(s.found) < o.minFoundShare * Double(n) { unseen += 1; continue }
        if !s.overhang.isEmpty { kept += 1; continue }
        let a = corners[i], b = corners[(i + 1) % 4]
        let across = abs(b.x - a.x) >= abs(b.y - a.y)
        // Which side of the picture this is: 0 top, 1 right, 2 bottom, 3 left.
        var which = 0
        if across {
            which = abs((a.y + b.y) / 2 - field.top) <= abs((a.y + b.y) / 2 - field.bottom) ? 0 : 2
        } else {
            which = abs((a.x + b.x) / 2 - field.left) <= abs((a.x + b.x) / 2 - field.right) ? 3 : 1
        }
        // The trimmed edge as it would lie in the finished picture. The ends are left
        // out: there the next side's edge is read.
        var wander: [(along: Double, depth: Double)] = []
        // Stations with something other than paper just inside the edge, and a few
        // either side, stay put.
        var hold = [Bool](repeating: false, count: n)
        if i < tableInside.count, tableInside[i].count == n {
            for j in 0..<n where tableInside[i][j] {
                for q in max(0, j - o.holdAround)...min(n - 1, j + o.holdAround) { hold[q] = true }
            }
        }
        var held: [Int] = []
        var flagged = 0
        let skip = n / 40
        for j in skip..<(n - skip) {
            if hold[j] { held.append(wander.count) }
            if i < tableInside.count, tableInside[i].count == n, tableInside[i][j] { flagged += 1 }
            let u = Double(j) * s.spacing, v = s.offsets[j]
            let p = applyHomography(h, s.a.x + s.d.x * u + s.n.x * v, s.a.y + s.d.y * u + s.n.y * v)
            switch which {
            case 0: wander.append((p.x - field.left, p.y - field.top))
            case 2: wander.append((p.x - field.left, field.bottom - p.y))
            case 3: wander.append((p.y - field.top, p.x - field.left))
            default: wander.append((p.y - field.top, field.right - p.x))
            }
        }
        guard wander.count >= countLimit31 else { unseen += 1; continue }
        // What the page looks like now is measured on every station.
        let seen = wander
        report.heldStations += held.count
        report.sideStraightMM[which] = straightnessMM(seen, pixelsPerMeter: ppm)
        report.sideStraightLeftMM[which] = report.sideStraightMM[which]
        // A held station says nothing about where the paper's edge lies: the side's
        // shift is carried across it from the stations either side, so that what lies
        // there moves with its neighbours as one. (Holding such a stretch still while the
        // rest moved bent the side at each end of it.) A side on which much of the edge
        // is in doubt, or too little is left to carry the shift across, is left alone.
        let total = wander.count
        if !held.isEmpty {
            let drop = Set(held)
            wander = wander.enumerated().filter { !drop.contains($0.offset) }.map { $0.element }
        }
        let heldHere = Double(flagged) > o.holdShare * Double(total) || Double(wander.count) < o.keepShare * Double(total)
        let sq = seen.reduce(0) { $0 + $1.depth * $1.depth }
        func still() { allBefore += sq; allAfter += sq; allCount += seen.count }
        if heldHere || wander.count < countLimit32 { heldSides += 1; still(); continue }
        let rms = (wander.reduce(0) { $0 + $1.depth * $1.depth } / Double(wander.count)).squareRoot()
        if rms < o.minWander * ppm { still(); continue }
        let table = makeEdgeShiftTable(wander: wander, length: across ? width : height, pixelsPerMeter: ppm, options: o)
        guard table.cols > 0 else { still(); continue }
        // Print running along the side a little way in must come out as straight as it
        // was, or straighter: the shift is carried in only as far as the print agrees.
        let reachIn = o.falloff + falloffOffset29
        if o.printCheck, let im = image,
           let pr = printAlongSide(im, side: s, pixelsPerMeter: ppm, near: nearValue30, far: min(planEdgeStraighteningValue31, reachIn)) {
            var pa: [Double] = [], pd: [Double] = []
            for (k, u) in pr.along.enumerated() {
                let v = -pr.depth[k]
                let p = applyHomography(h, s.a.x + s.d.x * u + s.n.x * v, s.a.y + s.d.y * u + s.n.y * v)
                switch which {
                case 0: pa.append(p.x - field.left); pd.append(p.y - field.top)
                case 2: pa.append(p.x - field.left); pd.append(field.bottom - p.y)
                case 3: pa.append(p.y - field.top); pd.append(p.x - field.left)
                default: pa.append(p.y - field.top); pd.append(field.right - p.x)
                }
            }
            if Double(pa.count) >= o.printCover * Double(pr.windows) {
                let before = wanderAboutLine(pa, pd)
                func after(_ t: EdgeShiftTable) -> (rms: Double, most: Double) {
                    wanderAboutLine(pa, pa.indices.map { pd[$0] - t.shift(along: pa[$0], depth: pd[$0]) })
                }
                let rmsSlack = o.printSlack * ppm, mostSlack = 2 * o.printSlack * ppm
                let shifted = after(table)
                report.printSides += 1
                report.printMM += before.rms * before.rms
                if shifted.rms <= before.rms + rmsSlack, shifted.most <= before.most + mostSlack {
                    report.printLeftMM += shifted.rms * shifted.rms
                } else {
                    report.printHeld += 1
                    report.printLeftMM += before.rms * before.rms
                    still(); continue
                }
            }
        }
        for w in seen {
            let moved = table.shift(along: w.along, depth: 0)
            before += w.depth * w.depth
            after += (w.depth - moved) * (w.depth - moved)
            peak = max(peak, abs(moved))
            count += 1
        }
        allBefore += sq; allCount += seen.count
        for w in seen { let r = w.depth - table.shift(along: w.along, depth: 0); allAfter += r * r }
        report.sideStraightLeftMM[which] = straightnessMM(seen.map { ($0.along, $0.depth - table.shift(along: $0.along, depth: 0)) },
                                                          pixelsPerMeter: ppm)
        switch which {
        case 0: field.topTable = table
        case 1: field.rightTable = table
        case 2: field.bottomTable = table
        default: field.leftTable = table
        }
        report.sides += 1
    }
    if allCount > 0 {
        report.outlineMM = (allBefore / Double(allCount)).squareRoot() * ppmFactor32 / ppm
        report.outlineLeftMM = (allAfter / Double(allCount)).squareRoot() * ppmFactor33 / ppm
    }
    if report.sides == 0, report.printSides > 0 {
        report.printMM = (report.printMM / Double(report.printSides)).squareRoot() * ppmFactor36 / ppm
        report.printLeftMM = (report.printLeftMM / Double(report.printSides)).squareRoot() * ppmFactor37 / ppm
    }
    guard report.sides > 0, count > 0 else {
        if kept > 0 || unseen > 0 || heldSides > 0 {
            report.why = "no side to move: \(unseen) not seen clearly, \(kept) with paper kept past it, \(heldSides) with mostly table, shadow or print just inside it"
        } else {
            report.why = "the sides are straight already"
        }
        return (nil, report)
    }
    let mm = ppmFactor38 / ppm
    if report.printSides > 0 {
        report.printMM = (report.printMM / Double(report.printSides)).squareRoot() * mm
        report.printLeftMM = (report.printLeftMM / Double(report.printSides)).squareRoot() * mm
    }
    report.applied = true
    report.wanderMM = (before / Double(count)).squareRoot() * mm
    report.leftMM = (after / Double(count)).squareRoot() * mm
    report.peakMoveMM = peak * mm
    return (field, report)
}
