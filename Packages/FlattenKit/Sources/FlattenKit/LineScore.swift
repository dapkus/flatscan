import Foundation

// A second yardstick, for pages with no target: lines of print are straight and
// parallel on the paper, so they should be in the picture. This finds the lines of
// text (and ruled lines) and says how far each is from straight, and how far they are
// from parallel. It cannot see a page stretched evenly along its lines; the dot target
// can.

public struct LineScore: Codable, Equatable {
    /// Lines long enough to measure, and their length in all, millimetres.
    public var linesMeasured = 0
    public var totalLengthMM = 0.0
    /// True when the lines run along the picture's x axis, false when down it.
    public var linesRunAlongX = true
    /// Distance of the lines from their own best straight fits, millimetres: over all
    /// points, the median over lines of each line's RMS, and the largest (smoothed).
    public var rms = 0.0
    public var medianLineRms = 0.0
    public var max = 0.0
    /// Where the largest is: [x, y] in millimetres from the picture's top-left.
    public var worstAtMM: [Double] = []
    /// Spread of the lines' directions, degrees: standard deviation weighted by length,
    /// and the span from the 5th to the 95th percentile. Zero when all are parallel.
    public var angleSpreadDeg = 0.0
    public var angleRangeDeg = 0.0
    /// How many lines the directions were taken from: those of 80 mm or more when there
    /// are five or more of them, else all.
    public var linesForDirection = 0
    /// RMS deviation by place along the lines, in bins of `binMM` from the picture's
    /// edge: a crease that crosses the lines shows as a peak. -1 where nothing was measured.
    public var deviationAlong: [Double] = []
    /// Mean direction of the lines by place across them (down the page), degrees from
    /// the overall mean, in bins of `binMM`: a crease that runs with the lines shows as
    /// a step. -99 where nothing was measured.
    public var angleAcross: [Double] = []
    public var binMM = 20.0
    /// The margin: where lines begin (or end) one under another, their ends should lie
    /// on a straight line across the lines. This sees what the lines themselves cannot,
    /// a page bent about a crease that runs with its print. Lines on the margin, the
    /// distance of their ends from the best straight line (mm), and where the largest is.
    public var marginLines = 0
    public var marginRms = 0.0
    public var marginMax = 0.0
    public var marginWorstAtMM: [Double] = []
    /// False when there were too few lines for the numbers to mean much.
    public var enough = false

    public var plainWords: String {
        guard linesMeasured > 0 else { return "no lines of print found" }
        let margin = marginLines >= 8
            ? String(format: "; margin of %d lines off straight by %.2f mm RMS, %.2f max", marginLines, marginRms, marginMax)
            : "; no margin to measure"
        return String(format: "%d lines (%.0f mm)%@: bend %.2f mm RMS, %.2f median line, %.2f max at (%.0f, %.0f) mm; directions spread %.2f° (range %.2f°)",
                      linesMeasured, totalLengthMM, enough ? "" : ", too few to trust", rms, medianLineRms, max,
                      worstAtMM.first ?? 0, worstAtMM.last ?? 0, angleSpreadDeg, angleRangeDeg) + margin
    }
}

public struct LineScoreOptions {
    // MARK: Weights: limits and terms of a score or an energy (1)
    /// How far a line may step across itself from one strip to the next, mm.
    public var joinMM = 0.7
    // MARK: Method: a step size, a count or a grid of the arithmetic (2)
    /// Width of the strips in which lines are looked for, and the step between them, mm.
    public var stripMM = 8.0
    public var stepMM = 4.0
    public init() {}
}

/// Settled numbers beside `LineScoreOptions`: no caller sets them.
enum LineScoreLimits {
    // MARK: Weights: limits and terms of a score or an energy
    /// A pixel is ink when darker than this share of the light around it.
    static let darkShare = 0.8
    /// Shortest line measured, mm.
    static let minLengthMM = 40.0
    /// Tallest band of ink still taken for a line of print, mm. Taller is a box, a
    /// logo, a chart.
    static let maxHeightMM = 6.0
}

struct TextLine {
    /// Points along the line, mm in the picture: `along` the line's axis, `across` it.
    var along: [Double] = []
    var across: [Double] = []
    /// Where the ink is densest, `across` the line's axis, at each of those points.
    var densest: [Double] = []
    var lastStrip = 0
    var lastHeight = 0.0
}

/// Lines of print running along x in a map of ink (true = ink), `w` by `h`. A line loses
/// its two end strips unless `keepsEnds`. Such a strip may hold more than the line's end, the upright of a box whose top
/// the line is; so an end lies as far across from the strip before it as its densest ink does, not as the middle of all of it.
func traceLines(ink: [Bool], w: Int, h: Int, mmPerPixel: Double, options: LineScoreOptions, keepsEnds: Bool = false) -> [TextLine] {
    let ppm = 1 / mmPerPixel
    let strip = max(4, Int((options.stripMM * ppm).rounded())), step = max(2, Int((options.stepMM * ppm).rounded()))
    guard w > strip, h > 4 else { return [] }
    // Ink counted along each row, so a strip's row sums cost two lookups.
    var prefix = [Int32](repeating: 0, count: (w + 1) * h)
    for y in 0..<h {
        var run: Int32 = 0
        for x in 0..<w {
            if ink[y * w + x] { run += 1 }
            prefix[y * (w + 1) + x + 1] = run
        }
    }
    let smooth = max(0, Int((0.2 * ppm).rounded()))
    let minH = 0.2 * ppm, maxH = LineScoreLimits.maxHeightMM * ppm
    let tol = options.joinMM * ppm
    var live: [TextLine] = [], done: [TextLine] = []
    var k = 0, x0 = 0
    var profile = [Double](repeating: 0, count: h), sm = [Double](repeating: 0, count: h)
    while x0 + strip <= w {
        for y in 0..<h {
            profile[y] = Double(prefix[y * (w + 1) + x0 + strip] - prefix[y * (w + 1) + x0]) / Double(strip)
        }
        if smooth > 0 {
            for y in 0..<h {
                var s = 0.0, n = 0.0
                for d in -smooth...smooth where y + d >= 0 && y + d < h { s += profile[y + d]; n += 1 }
                sm[y] = s / n
            }
        } else { sm = profile }
        // Bands of ink.
        var bands: [(c: Double, densest: Double, height: Double)] = []
        var y = 0
        while y < h {
            guard sm[y] > 0.06 else { y += 1; continue }
            var e = y, ws = 0.0, wy = 0.0, ds = 0.0, dy = 0.0
            while e < h && sm[e] > 0.06 {
                ws += sm[e]; wy += sm[e] * Double(e)
                ds += sm[e] * sm[e]; dy += sm[e] * sm[e] * Double(e)
                e += 1
            }
            let height = Double(e - y)
            if height >= minH, height <= maxH, y > 0, e < h { bands.append((wy / ws, dy / ds, height)) }
            y = e
        }
        let xc = (Double(x0) + Double(strip) / 2) * mmPerPixel
        // Join each band to the line it carries on.
        var used = [Bool](repeating: false, count: bands.count)
        var pairs: [(d: Double, line: Int, band: Int)] = []
        for (li, l) in live.enumerated() {
            let gap = Double(k - l.lastStrip)
            guard gap <= 2, let last = l.across.last else { continue }
            for (bi, b) in bands.enumerated() {
                let d = abs(b.c * mmPerPixel - last) * ppm
                guard d <= tol * gap, abs(b.height - l.lastHeight) <= Swift.max(1.0 * ppm, 0.6 * l.lastHeight) else { continue }
                pairs.append((d, li, bi))
            }
        }
        pairs.sort { $0.d < $1.d }
        var lineUsed = Set<Int>()
        for p in pairs where !used[p.band] && !lineUsed.contains(p.line) {
            used[p.band] = true; lineUsed.insert(p.line)
            live[p.line].along.append(xc); live[p.line].across.append((bands[p.band].c + 0.5) * mmPerPixel)
            live[p.line].densest.append((bands[p.band].densest + 0.5) * mmPerPixel)
            live[p.line].lastStrip = k; live[p.line].lastHeight = bands[p.band].height
        }
        // Lines that have ended.
        var still: [TextLine] = []
        for l in live { if k - l.lastStrip >= 2 { done.append(l) } else { still.append(l) } }
        live = still
        for (bi, b) in bands.enumerated() where !used[bi] {
            live.append(TextLine(along: [xc], across: [(b.c + 0.5) * mmPerPixel], densest: [(b.densest + 0.5) * mmPerPixel],
                                 lastStrip: k, lastHeight: b.height))
        }
        k += 1; x0 += step
    }
    done += live
    let minPoints = max(4, Int(((LineScoreLimits.minLengthMM - options.stripMM) / options.stepMM).rounded(.up)) + 1)
    // A line's two end strips are only partly filled with print, and read roughly: they go where nothing hangs on them.
    return done.filter { $0.along.count >= minPoints + 2 }.map { l in
        var t = l
        let n = l.along.count
        if keepsEnds {
            t.across[0] = l.across[1] + l.densest[0] - l.densest[1]
            t.across[n - 1] = l.across[n - 2] + l.densest[n - 1] - l.densest[n - 2]
            return t
        }
        t.along = Array(l.along[1..<(n - 1)]); t.across = Array(l.across[1..<(n - 1)])
        return t
    }
}

/// Where a line of print begins (or ends): the last ink along it before a gap of 3 mm,
/// in a map of ink the line runs along x in. Nil for a line that runs off the picture.
func lineEnd(_ l: TextLine, slope: Double, mx: Double, my: Double, forward: Bool,
             ink map: [Bool], w mw: Int, h mh: Int, mmPerPixel: Double) -> Vec2? {
    let ppm = 1 / mmPerPixel
    let half = Swift.max(0.6 * ppm, 0.5 * l.lastHeight), limit = Int(3 * ppm)
    var x = Int(((forward ? l.along.last! : l.along.first!) * ppm).rounded())
    var last: Int? = nil, gap = 0
    while x >= 0, x < mw {
        let yc = (my + slope * (Double(x) * mmPerPixel - mx)) * ppm
        var any = false
        var y = Swift.max(0, Int(yc - half))
        while y <= Swift.min(mh - 1, Int(yc + half)) { if map[y * mw + x] { any = true; break }; y += 1 }
        if any { last = x; gap = 0 } else { gap += 1; if gap > limit { break } }
        x += forward ? 1 : -1
    }
    // A line that runs off the picture has no end to speak of.
    guard x >= 0, x < mw, let e = last else { return nil }
    let along = (Double(e) + 0.5) * mmPerPixel
    return Vec2(along, my + slope * (along - mx))
}

/// The margin among line ends `p` (x along the lines, y across, mm): the ends that lie
/// on the straight line across the lines that most of them lie on. Their places in `p`,
/// or nil when fewer than eight do.
func marginEnds(_ p: [Vec2]) -> [Int]? {
    guard p.count >= 8 else { return nil }
    func fit(_ q: [Vec2]) -> (a: Double, b: Double) {
        let n = Double(q.count), my = q.reduce(0) { $0 + $1.y } / n, mx = q.reduce(0) { $0 + $1.x } / n
        var syy = 0.0, sxy = 0.0
        for v in q { syy += (v.y - my) * (v.y - my); sxy += (v.y - my) * (v.x - mx) }
        let b = syy > 0 ? sxy / syy : 0
        return (mx - b * my, b)
    }
    var best: [Int] = []
    for i in 0..<p.count { for j in (i + 1)..<p.count where abs(p[i].y - p[j].y) > 30 {
        let b = (p[j].x - p[i].x) / (p[j].y - p[i].y)
        guard abs(b) < 0.05 else { continue }
        let inl = p.indices.filter { abs(p[$0].x - (p[i].x + b * (p[$0].y - p[i].y))) < 0.8 }
        if inl.count > best.count { best = inl }
    } }
    guard best.count >= 8 else { return nil }
    // A bent margin leaves that line by degrees: take in each further end that lies
    // within 0.8 mm of where its nearest neighbours on the margin put it. Ends on
    // another straight line beside it (an indent, a second column) stay out.
    let f = fit(best.map { p[$0] })
    var inSet = [Bool](repeating: false, count: p.count)
    for i in best { inSet[i] = true }
    var grew = true
    while grew {
        grew = false
        for (i, q) in p.enumerated() where !inSet[i] {
            var above: Vec2?, below: Vec2?
            for (j, r) in p.enumerated() where inSet[j] && abs(r.y - q.y) < 40 {
                if r.y <= q.y { if above == nil || r.y > above!.y { above = r } }
                else if below == nil || r.y < below!.y { below = r }
            }
            let predicted: Double
            if let a = above, let b = below, b.y > a.y { predicted = a.x + (b.x - a.x) * (q.y - a.y) / (b.y - a.y) }
            else if let n = above ?? below { predicted = n.x + f.b * (q.y - n.y) }
            else { continue }
            if abs(q.x - predicted) < 0.8 { inSet[i] = true; grew = true }
        }
    }
    return p.indices.filter { inSet[$0] }
}

/// How straight and how parallel the lines of print in a picture are.
public func scoreLines(_ image: RGB8Image, mmPerPixel: Double, options: LineScoreOptions = LineScoreOptions()) -> LineScore {
    guard mmPerPixel > 0, image.width > 16, image.height > 16 else { return LineScore() }
    return scoreLines(ink: inkMap(image, mmPerPixel: mmPerPixel, darkShare: LineScoreLimits.darkShare),
                      w: image.width, h: image.height, mmPerPixel: mmPerPixel, options: options)
}

/// `scoreLines` on an ink map already found (`inkMap` with `LineScoreLimits.darkShare`) for a
/// picture `w` × `h`.
func scoreLines(ink: [Bool], w: Int, h: Int, mmPerPixel: Double, options: LineScoreOptions = LineScoreOptions()) -> LineScore {
    var score = LineScore()
    guard mmPerPixel > 0, w > 16, h > 16, ink.count == w * h else { return score }
    var turned = [Bool](repeating: false, count: w * h)      // x and y exchanged
    for y in 0..<h { for x in 0..<w where ink[y * w + x] { turned[x * h + y] = true } }

    let alongX = traceLines(ink: ink, w: w, h: h, mmPerPixel: mmPerPixel, options: options)
    let alongY = traceLines(ink: turned, w: h, h: w, mmPerPixel: mmPerPixel, options: options)
    func length(_ l: [TextLine]) -> Double { l.reduce(0) { $0 + ($1.along.last! - $1.along.first!) + options.stripMM } }
    let useX = length(alongX) >= length(alongY)
    let lines = useX ? alongX : alongY
    score.linesRunAlongX = useX
    score.linesMeasured = lines.count
    score.totalLengthMM = length(lines)
    guard !lines.isEmpty else { return score }

    let alongSize = Double(useX ? w : h) * mmPerPixel, acrossSize = Double(useX ? h : w) * mmPerPixel
    let nAlong = max(1, Int((alongSize / score.binMM).rounded(.up))), nAcross = max(1, Int((acrossSize / score.binMM).rounded(.up)))
    var devSq = [Double](repeating: 0, count: nAlong), devN = [Double](repeating: 0, count: nAlong)
    var angSum = [Double](repeating: 0, count: nAcross), angW = [Double](repeating: 0, count: nAcross)
    // Where each line of print begins and ends: the last ink along it before a gap of 3 mm.
    let map = useX ? ink : turned, mw = useX ? w : h, mh = useX ? h : w
    func end(_ l: TextLine, slope: Double, mx: Double, my: Double, forward: Bool) -> Vec2? {
        lineEnd(l, slope: slope, mx: mx, my: my, forward: forward, ink: map, w: mw, h: mh, mmPerPixel: mmPerPixel)
    }
    var starts: [Vec2] = [], ends: [Vec2] = []
    var all = 0.0, allN = 0.0, lineRms: [Double] = [], angles: [(a: Double, w: Double, across: Double)] = []
    for l in lines {
        let n = Double(l.along.count)
        let mx = l.along.reduce(0, +) / n, my = l.across.reduce(0, +) / n
        var sxx = 0.0, sxy = 0.0
        for i in 0..<l.along.count { sxx += (l.along[i] - mx) * (l.along[i] - mx); sxy += (l.along[i] - mx) * (l.across[i] - my) }
        let slope = sxx > 0 ? sxy / sxx : 0
        let dev = (0..<l.along.count).map { (l.across[$0] - my - slope * (l.along[$0] - mx)) * Maths.cos(Maths.atan(slope)) }
        if let p = end(l, slope: slope, mx: mx, my: my, forward: false) { starts.append(p) }
        if let p = end(l, slope: slope, mx: mx, my: my, forward: true) { ends.append(p) }
        let sq = dev.reduce(0) { $0 + $1 * $1 }
        all += sq; allN += n
        lineRms.append((sq / n).squareRoot())
        angles.append((Maths.atan(slope) * 180 / Double.pi, l.along.last! - l.along.first!, my))
        for i in 0..<dev.count {
            let b = min(nAlong - 1, max(0, Int(l.along[i] / score.binMM)))
            devSq[b] += dev[i] * dev[i]; devN[b] += 1
            // The largest, after a median of three takes out a single stray point.
            let a = dev[max(0, i - 1)], c = dev[min(dev.count - 1, i + 1)]
            let m = Swift.max(Swift.min(a, dev[i]), Swift.min(Swift.max(a, dev[i]), c))
            if abs(m) > score.max {
                score.max = abs(m)
                score.worstAtMM = useX ? [l.along[i], l.across[i]] : [l.across[i], l.along[i]]
            }
        }
    }
    score.rms = (all / allN).squareRoot()
    lineRms.sort()
    score.medianLineRms = lineRms[lineRms.count / 2]
    // A short line's direction is poorly known (0.1 mm of jitter turns a 40 mm line by
    // a third of a degree), so where there are enough long lines, they alone speak.
    let long = angles.filter { $0.w >= 80 - options.stripMM }
    if long.count >= 5 { angles = long }
    score.linesForDirection = angles.count
    let wsum = angles.reduce(0) { $0 + $1.w }
    let mean = angles.reduce(0) { $0 + $1.a * $1.w } / wsum
    score.angleSpreadDeg = (angles.reduce(0) { $0 + ($1.a - mean) * ($1.a - mean) * $1.w } / wsum).squareRoot()
    let sorted = angles.map { $0.a }.sorted()
    score.angleRangeDeg = sorted[min(sorted.count - 1, Int(0.95 * Double(sorted.count)))] - sorted[Int(0.05 * Double(sorted.count))]
    for a in angles {
        let b = min(nAcross - 1, max(0, Int(a.across / score.binMM)))
        angSum[b] += (a.a - mean) * a.w; angW[b] += a.w
    }
    func r3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
    score.deviationAlong = (0..<nAlong).map { devN[$0] > 0 ? r3((devSq[$0] / devN[$0]).squareRoot()) : -1 }
    score.angleAcross = (0..<nAcross).map { angW[$0] > 0 ? r3(angSum[$0] / angW[$0]) : -99 }
    // The margin: the straight line across the lines that most line ends lie on.
    func margin(_ p: [Vec2]) -> (n: Int, rms: Double, max: Double, at: Vec2)? {
        guard let m = marginEnds(p) else { return nil }
        let best = m.map { p[$0] }
        let n = Double(best.count), my = best.reduce(0) { $0 + $1.y } / n, mx = best.reduce(0) { $0 + $1.x } / n
        var syy = 0.0, sxy = 0.0
        for v in best { syy += (v.y - my) * (v.y - my); sxy += (v.y - my) * (v.x - mx) }
        let fb = syy > 0 ? sxy / syy : 0, fa = mx - fb * my
        let dev = best.map { $0.x - fa - fb * $0.y }
        let k = dev.indices.max { abs(dev[$0]) < abs(dev[$1]) }!
        return (best.count, (dev.reduce(0) { $0 + $1 * $1 } / Double(dev.count)).squareRoot(), abs(dev[k]), best[k])
    }
    let ms = margin(starts), me = margin(ends)
    if let m = [ms, me].compactMap({ $0 }).max(by: { $0.n < $1.n }) {
        score.marginLines = m.n; score.marginRms = m.rms; score.marginMax = m.max
        score.marginWorstAtMM = useX ? [m.at.x, m.at.y] : [m.at.y, m.at.x]
    }
    score.enough = lines.count >= 5 && score.totalLengthMM >= 400
    return score
}

/// The picture with each line measured drawn over it in green, and its best straight
/// fit in red.
public func lineDebugPicture(_ image: RGB8Image, mmPerPixel: Double, options: LineScoreOptions = LineScoreOptions()) -> RGB8Image {
    var out = image
    let light = LightMap(image)
    let w = light.width, h = light.height
    let ppm = 1 / mmPerPixel
    var ink = [Bool](repeating: false, count: w * h)
    let window = max(3, Int((4 * ppm).rounded()))
    for y in 0..<h { for x in 0..<w where light.lum[y * w + x] < LineScoreLimits.darkShare * light.mean(x: x, y: y, radius: window) {
        ink[y * w + x] = true
    } }
    var turned = [Bool](repeating: false, count: w * h)
    for y in 0..<h { for x in 0..<w where ink[y * w + x] { turned[x * h + y] = true } }
    let a = traceLines(ink: ink, w: w, h: h, mmPerPixel: mmPerPixel, options: options)
    let b = traceLines(ink: turned, w: h, h: w, mmPerPixel: mmPerPixel, options: options)
    func length(_ l: [TextLine]) -> Double { l.reduce(0) { $0 + $1.along.last! - $1.along.first! + options.stripMM } }
    let useX = length(a) >= length(b)
    func plot(_ along: Double, _ across: Double, _ c: (UInt8, UInt8, UInt8)) {
        let p = Int((along * ppm).rounded()), q = Int((across * ppm).rounded())
        let (x, y) = useX ? (p, q) : (q, p)
        guard x >= 0, y >= 0, x < out.width, y < out.height else { return }
        out.setPixel(x, y, c)
    }
    for l in useX ? a : b {
        let n = Double(l.along.count)
        let mx = l.along.reduce(0, +) / n, my = l.across.reduce(0, +) / n
        var sxx = 0.0, sxy = 0.0
        for i in 0..<l.along.count { sxx += (l.along[i] - mx) * (l.along[i] - mx); sxy += (l.along[i] - mx) * (l.across[i] - my) }
        let slope = sxx > 0 ? sxy / sxx : 0
        var t = l.along.first!
        while t <= l.along.last! { plot(t, my + slope * (t - mx), (255, 40, 40)); t += mmPerPixel }
        for i in 1..<l.along.count {
            var u = l.along[i - 1]
            while u <= l.along[i] {
                let f = (u - l.along[i - 1]) / (l.along[i] - l.along[i - 1])
                plot(u, l.across[i - 1] + f * (l.across[i] - l.across[i - 1]), (30, 200, 60)); u += mmPerPixel
            }
        }
    }
    return out
}
