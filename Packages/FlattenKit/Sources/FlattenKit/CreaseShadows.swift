import Foundation

// Evening the light on a crumpled page.
//
// A crumpled sheet, opened out, is a patchwork of small facets, each turned its own way
// to the light: the paper's white runs from deep shade to glare over a few centimetres.
// Shading.swift fits one smooth surface to a panel and cannot follow that. A pass that
// followed anything (a fine local percentile, as tried and left off in PLAN.md) took a pale
// grey block of print for a shadow and whitened it.
//
// This pass follows the paper only through gradual changes. Light changes gradually
// across paper, or at a crease; print has an edge.
//
//   1. The page is everything but the white (or grey) painted round it: pixels of that
//      colour joined to the picture's border.
//   2. Lay a fine grid over the picture. In each cell take a high percentile of every
//      colour channel: paper, not the thin strokes of print on it.
//   3. Close the grid (a running maximum, then a running minimum): print and tints
//      narrower than the kernel are filled from the paper beside them.
//   4. Cells far darker than their surroundings are pictures.
//   5. Start from the cells about as bright as the page's own paper. Take in, step by
//      step, every cell that differs only a little, in every channel, from a neighbour
//      already taken. What is never reached (a grey block, a tinted box, a picture, a
//      shadow with a hard edge all round) is not the light's doing as far as this can
//      tell: its background is filled in from the paper round it, and it keeps its tone.
//   6. Divide every pixel by the background at its place, and set the white point.
//      What comes out brighter than paper white is squeezed in
//      under 255, as in Shading.swift, never cut off.
//
// What it does not do: take out a shadow with a hard edge all round (a facet between
// sharp creases), which looks the same as a block of grey print; or bring back paper the
// photo burnt out to white. A printed tint that fades into the paper with no edge, wider
// than the kernel, is taken for light and evened: the same is true of Shading.swift.
//
// Measured on fourteen flattened test pages with a Python copy of these steps
// (tools/crease_shadows): on the ten crumpled ones the dark end of the paper's white
// (its 5th percentile) rose from 183–216 to 200–226 and the bright end came down from
// 249–254 to 244–245; print kept its depth against the paper; the grey steps kept their
// order. It is off by default until it has been run in the app on real scans: see
// tools/crease_shadows/README.md.
//
// Nothing here knows what is printed on the page.

public struct CreaseShadowOptions {
    public var enabled = false
    /// Side of a grid cell, meters.
    public var cell = 0.002
    /// The level of bare paper in a cell: this fraction of its pixels are darker.
    public var percentile = 0.9
    /// Dark things narrower than this are print and are filled over, meters.
    public var kernel = 0.008
    /// How far round a cell its surroundings reach, meters.
    public var wide = 0.05
    /// A background this share of its surroundings or darker is a picture.
    public var contentShare = 0.5
    /// Following starts from the cells at least this share of the page's paper level, in
    /// every channel.
    public var seedShare = 0.93
    /// From a cell to the next the light changes by this fraction at most, in any
    /// channel. A greater change is an edge, and is not crossed.
    public var followStep = 0.07
    /// When less than this share of the page is followed as paper, nothing is done.
    public var minPaper = 0.25
    /// What white paper is brought to, 0…255.
    public var paperWhite = 240.0
    /// The most and least a pixel may be scaled by.
    public var maxGain = 3.0
    public var minGain = 0.5
    /// The brightest share of the paper, whose middle colour is the sheet's.
    public var whiteShare = 0.15
    /// The most a channel may be changed against the others to make the paper neutral.
    public var maxColourChange = 1.0 / 3
    /// After that change the paper's channels must agree to within this fraction, or the
    /// colour is left alone.
    public var neutralTolerance = 0.03
    public init() {}
}

public struct CreaseShadowReport: Codable, Equatable {
    /// Whether the brightness was evened, and whether the colour was corrected too.
    public var applied: Bool
    public var colourCorrected: Bool
    /// Why something was not done; nil when all of it was.
    public var reason: String? = nil
    /// What each channel of the paper was multiplied by against its brightness (red,
    /// green, blue); all 1 when the colour was left alone.
    public var colourGains: [Double] = [1, 1, 1]
    /// Share of the page followed as paper, and share taken for pictures. The rest was
    /// behind an edge and kept its tone.
    public var followedShare: Double = 0
    public var pictureShare: Double = 0
    /// How uneven the followed paper's brightness is: its standard deviation as a
    /// percentage of its mean, before and after.
    public var spreadBeforePercent: Double = 0
    public var spreadAfterPercent: Double = 0
    public var seconds: Double = 0

    public var plainWords: String {
        guard applied else { return "crease shadows not evened: \(reason ?? "no reason given")" }
        var s = "crease shadows evened: paper's brightness varied by \(spreadBeforePercent)% of its mean, now \(spreadAfterPercent)%"
        s += "; \(Int((followedShare * 100).rounded()))% of the page followed as paper, \(Int((pictureShare * 100).rounded()))% taken for pictures"
        s += colourCorrected ? "; white point set (channel gains \(colourGains))" : "; colour left alone (\(reason ?? "paper not near white"))"
        return s + "; \(seconds) s"
    }
}

/// The grid of paper levels: per cell a high percentile of each channel, or nil where
/// too few of its pixels belong to the page.
struct PaperGrid {
    var gw: Int, gh: Int, cell: Int
    var v: [[Double]]          // three channels, gw × gh; -1 where not known
    func lum(_ i: Int) -> Double { 0.299 * v[0][i] + 0.587 * v[1][i] + 0.114 * v[2][i] }
}

/// A running maximum (or minimum) over a square of the given radius; cells not known
/// (negative) take no part and stay unknown unless a known one is in reach.
func runningExtreme(_ a: [Double], _ gw: Int, _ gh: Int, radius r: Int, maximum: Bool) -> [Double] {
    guard r > 0 else { return a }
    func better(_ x: Double, _ y: Double) -> Double {
        if x < 0 { return y }
        if y < 0 { return x }
        return maximum ? max(x, y) : min(x, y)
    }
    var mid = a
    for y in 0..<gh { for x in 0..<gw {
        var m = -1.0
        for k in max(0, x - r)...min(gw - 1, x + r) { m = better(m, a[y * gw + k]) }
        mid[y * gw + x] = m
    } }
    var out = mid
    for y in 0..<gh { for x in 0..<gw {
        var m = -1.0
        for k in max(0, y - r)...min(gh - 1, y + r) { m = better(m, mid[k * gw + x]) }
        out[y * gw + x] = m
    } }
    return out
}

/// The mean over a square of the given radius, of known cells only.
func runningMean(_ a: [Double], _ gw: Int, _ gh: Int, radius r: Int) -> [Double] {
    guard r > 0 else { return a }
    var sum = [Double](repeating: 0, count: (gw + 1) * (gh + 1)), cnt = sum
    for y in 0..<gh {
        var rs = 0.0, rc = 0.0
        for x in 0..<gw {
            let q = a[y * gw + x]
            if q >= 0 { rs += q; rc += 1 }
            sum[(y + 1) * (gw + 1) + x + 1] = sum[y * (gw + 1) + x + 1] + rs
            cnt[(y + 1) * (gw + 1) + x + 1] = cnt[y * (gw + 1) + x + 1] + rc
        }
    }
    var out = a
    for y in 0..<gh { for x in 0..<gw {
        let x0 = max(0, x - r), x1 = min(gw, x + r + 1), y0 = max(0, y - r), y1 = min(gh, y + r + 1)
        func box(_ t: [Double]) -> Double {
            t[y1 * (gw + 1) + x1] - t[y0 * (gw + 1) + x1] - t[y1 * (gw + 1) + x0] + t[y0 * (gw + 1) + x0]
        }
        let n = box(cnt)
        out[y * gw + x] = n > 0 ? box(sum) / n : -1
    } }
    return out
}

/// The sheet's colour: the middle colour of the brightest share of the paper cells,
/// each first divided by `light` (its brightness there) so that shadow does not choose.
func sheetColour(_ grid: PaperGrid, paper: [Bool], light: [Double]?, share: Double) -> [Double]? {
    var items: [(l: Double, i: Int, k: Double)] = []
    for i in 0..<(grid.gw * grid.gh) where paper[i] && grid.v[0][i] >= 0 {
        let k = light.map { $0[i] > 1 ? 1 / $0[i] : 0 } ?? 1
        guard k > 0 else { continue }
        items.append((grid.lum(i) * k, i, k))
    }
    guard items.count >= 8 else { return nil }
    items.sort { $0.l > $1.l }
    let top = items.prefix(max(8, Int(Double(items.count) * share)))
    return (0..<3).map { c in
        let s = top.map { grid.v[c][$0.i] * $0.k }.sorted()
        return s[s.count / 2]
    }
}

func paperChroma(_ p: [Double]) -> Double {
    let l = 0.299 * p[0] + 0.587 * p[1] + 0.114 * p[2]
    guard l > 0 else { return 0 }
    return p.map { abs($0 / l - 1) }.max() ?? 0
}

func paperSpread(_ grid: PaperGrid, paper: [Bool]) -> Double {
    var s = 0.0, s2 = 0.0, n = 0.0
    for i in 0..<(grid.gw * grid.gh) where paper[i] && grid.v[0][i] >= 0 {
        let l = grid.lum(i)
        s += l; s2 += l * l; n += 1
    }
    guard n > 1, s > 0 else { return 0 }
    let mean = s / n
    return max(0, s2 / n - mean * mean).squareRoot() / mean
}

/// True for the pixels painted round the page: those of an `ignore` colour joined to the
/// picture's border through others of such a colour. White burnt out inside the page is
/// not joined to the border and stays page.
func paintedSurround(_ image: RGB8Image, ignore: [(UInt8, UInt8, UInt8)]) -> [Bool] {
    let w = image.width, h = image.height
    var outside = [Bool](repeating: false, count: w * h)
    guard !ignore.isEmpty, w > 0, h > 0 else { return outside }
    image.pixels.withUnsafeBufferPointer { p in
        @inline(__always) func painted(_ i: Int) -> Bool {
            for c in ignore where p[i * 3] == c.0 && p[i * 3 + 1] == c.1 && p[i * 3 + 2] == c.2 { return true }
            return false
        }
        var stack: [Int] = []
        func start(_ i: Int) {
            if !outside[i], painted(i) { outside[i] = true; stack.append(i) }
        }
        for x in 0..<w { start(x); start((h - 1) * w + x) }
        for y in 0..<h { start(y * w); start(y * w + w - 1) }
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            if x > 0 { start(i - 1) }
            if x < w - 1 { start(i + 1) }
            if y > 0 { start(i - w) }
            if y < h - 1 { start(i + w) }
        }
    }
    return outside
}

/// The grid of paper levels over the page's pixels: per cell the `percentile` level of
/// each channel, or -1 where under 30% of the cell is page.
private func pageGrid(_ image: RGB8Image, outside: [Bool], cell: Int, percentile: Double) -> PaperGrid {
    let w = image.width, h = image.height
    let gw = (w + cell - 1) / cell, gh = (h + cell - 1) / cell
    var v = [[Double]](repeating: [Double](repeating: -1, count: gw * gh), count: 3)
    image.pixels.withUnsafeBufferPointer { p in
        var hist = [Int](repeating: 0, count: 3 * 256)
        for gy in 0..<gh { for gx in 0..<gw {
            for k in 0..<(3 * 256) { hist[k] = 0 }
            var n = 0, total = 0
            for y in (gy * cell)..<min(h, gy * cell + cell) {
                for x in (gx * cell)..<min(w, gx * cell + cell) {
                    total += 1
                    if outside[y * w + x] { continue }
                    let i = (y * w + x) * 3
                    n += 1
                    hist[Int(p[i])] += 1; hist[256 + Int(p[i + 1])] += 1; hist[512 + Int(p[i + 2])] += 1
                }
            }
            guard n > 0, n * 10 >= total * 3 else { continue }
            let want = max(1, Int((Double(n) * (1 - percentile)).rounded(.up)))
            for c in 0..<3 {
                var seen = 0, k = 255
                while k > 0 { seen += hist[c * 256 + k]; if seen >= want { break }; k -= 1 }
                v[c][gy * gw + gx] = Double(k)
            }
        } }
    }
    return PaperGrid(gw: gw, gh: gh, cell: cell, v: v)
}

/// The cells reached from `start` through neighbours (up, down, left, right) that are
/// `allowed` and differ by `step` at most, as a fraction, in every channel of `back`.
func followPaper(_ back: [[Double]], _ gw: Int, _ gh: Int, start: [Bool], allowed: [Bool], step: Double) -> [Bool] {
    let count = gw * gh
    let lg = back.map { $0.map { log(max($0, 1)) } }
    let limit = log(1 + step)
    var taken = [Bool](repeating: false, count: count)
    var queue: [Int] = []
    for i in 0..<count where start[i] && allowed[i] { taken[i] = true; queue.append(i) }
    var head = 0
    while head < queue.count {
        let i = queue[head]; head += 1
        let x = i % gw, y = i / gw
        for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
            let xx = x + dx, yy = y + dy
            guard xx >= 0, yy >= 0, xx < gw, yy < gh else { continue }
            let j = yy * gw + xx
            guard allowed[j], !taken[j] else { continue }
            var close = true
            for c in 0..<3 where abs(lg[c][i] - lg[c][j]) > limit { close = false; break }
            if close { taken[j] = true; queue.append(j) }
        }
    }
    return taken
}

/// Cells not in `have` take the background round them: ring by ring inward (the mean of
/// the filled cells among the eight neighbours), then relaxed (each the mean of the
/// three-by-three round it, forty times) so that no seam shows. Returns which cells hold
/// a value in the end.
private func fillFromPaper(_ back: inout [[Double]], _ gw: Int, _ gh: Int, have: [Bool]) -> [Bool] {
    let count = gw * gh
    var filled = have
    var hole = (0..<count).filter { !have[$0] }
    for i in hole { for c in 0..<3 { back[c][i] = 0 } }
    while !hole.isEmpty {
        var next: [Int] = [], set: [(Int, Double, Double, Double)] = []
        for i in hole {
            let x = i % gw, y = i / gw
            var s0 = 0.0, s1 = 0.0, s2 = 0.0, n = 0.0
            for yy in max(0, y - 1)...min(gh - 1, y + 1) { for xx in max(0, x - 1)...min(gw - 1, x + 1) {
                let j = yy * gw + xx
                guard filled[j] else { continue }
                s0 += back[0][j]; s1 += back[1][j]; s2 += back[2][j]; n += 1
            } }
            if n > 0 { set.append((i, s0 / n, s1 / n, s2 / n)) } else { next.append(i) }
        }
        if set.isEmpty { break }
        for (i, a, b, c) in set { back[0][i] = a; back[1][i] = b; back[2][i] = c; filled[i] = true }
        hole = next
    }
    let holes = (0..<count).filter { !have[$0] && filled[$0] }
    if !holes.isEmpty {
        var fresh = [(Double, Double, Double)](repeating: (0, 0, 0), count: holes.count)
        for _ in 0..<40 {
            for (k, i) in holes.enumerated() {
                let x = i % gw, y = i / gw
                var s0 = 0.0, s1 = 0.0, s2 = 0.0, n = 0.0
                for yy in max(0, y - 1)...min(gh - 1, y + 1) { for xx in max(0, x - 1)...min(gw - 1, x + 1) {
                    let j = yy * gw + xx
                    guard filled[j] else { continue }
                    s0 += back[0][j]; s1 += back[1][j]; s2 += back[2][j]; n += 1
                } }
                fresh[k] = n > 0 ? (s0 / n, s1 / n, s2 / n) : (back[0][i], back[1][i], back[2][i])
            }
            for (k, i) in holes.enumerated() { back[0][i] = fresh[k].0; back[1][i] = fresh[k].1; back[2][i] = fresh[k].2 }
        }
    }
    return filled
}

/// Evens the light on a flattened page of crumpled paper, in place, and sets its white.
/// Pixels of an `ignore` colour joined to the picture's border (the white or grey painted
/// round the page) are neither measured nor changed.
@discardableResult
public func evenCreaseShadows(_ image: inout RGB8Image, pixelsPerMeter: Double,
                              ignore: [(UInt8, UInt8, UInt8)] = [(255, 255, 255)],
                              options: CreaseShadowOptions = CreaseShadowOptions()) -> CreaseShadowReport {
    let begun = ProcessInfo.processInfo.systemUptime
    var report = CreaseShadowReport(applied: false, colourCorrected: false)
    func done(_ why: String?) -> CreaseShadowReport {
        report.reason = why
        report.seconds = ((ProcessInfo.processInfo.systemUptime - begun) * 1000).rounded() / 1000
        return report
    }
    let w = image.width, h = image.height
    guard w > 16, h > 16, pixelsPerMeter > 0 else { return done("the picture is too small") }
    let cell = max(2, Int((options.cell * pixelsPerMeter).rounded()))
    let outside = paintedSurround(image, ignore: ignore)
    let grid = pageGrid(image, outside: outside, cell: cell, percentile: options.percentile)
    let gw = grid.gw, gh = grid.gh, count = gw * gh
    let known = (0..<count).map { grid.v[0][$0] >= 0 }
    let knownCount = known.filter { $0 }.count
    guard knownCount >= 16 else { return done("too little of the picture is page") }
    func lumOf(_ b: [[Double]], _ i: Int) -> Double { 0.299 * b[0][i] + 0.587 * b[1][i] + 0.114 * b[2][i] }

    // 3. Close: print narrower than the kernel is filled from the paper beside it.
    let r = max(1, Int((options.kernel / 2 * pixelsPerMeter / Double(cell)).rounded(.up)))
    var back = (0..<3).map { c -> [Double] in
        let up = runningExtreme(grid.v[c], gw, gh, radius: r, maximum: true)
        return runningExtreme(up, gw, gh, radius: r, maximum: false)
    }

    // 4. Pictures: far darker than their surroundings.
    let rw = max(r + 1, Int((options.wide / 2 * pixelsPerMeter / Double(cell)).rounded(.up)))
    let around = (0..<3).map { c in
        runningMean(runningExtreme(back[c], gw, gh, radius: rw, maximum: true), gw, gh, radius: rw)
    }
    var allowed = [Bool](repeating: false, count: count)
    var pictures = 0
    for i in 0..<count where known[i] {
        if lumOf(back, i) < options.contentShare * lumOf(around, i) { pictures += 1 } else { allowed[i] = true }
    }
    let allowedCount = allowed.filter { $0 }.count
    report.pictureShare = (Double(pictures) / Double(knownCount) * 1000).rounded() / 1000
    guard allowedCount > 0 else { return done("too little bare paper to go by (a page printed all over)") }
    // Where to start: the cells within a little of the page's own paper level (the level
    // nine tenths of the cells lie below), in every channel. A block of tint or a patch
    // of shade is not a start, however big; it is reached only if the light leads there.
    var seed = allowed
    for c in 0..<3 {
        var levels: [Double] = []
        levels.reserveCapacity(allowedCount)
        for i in 0..<count where allowed[i] { levels.append(back[c][i]) }
        levels.sort()
        let page = levels[min(allowedCount - 1, Int(Double(allowedCount) * 0.9))]
        for i in 0..<count where seed[i] && back[c][i] < options.seedShare * page { seed[i] = false }
    }

    // 5. Follow the paper through gradual changes of light.
    let paper = followPaper(back, gw, gh, start: seed, allowed: allowed, step: options.followStep)
    let paperCount = paper.filter { $0 }.count
    report.followedShare = (Double(paperCount) / Double(knownCount) * 1000).rounded() / 1000
    guard paperCount > 0, Double(paperCount) >= options.minPaper * Double(knownCount) else {
        return done("too little bare paper to go by (a page printed all over)")
    }
    let filled = fillFromPaper(&back, gw, gh, have: paper)
    for c in 0..<3 { for i in 0..<count where !filled[i] { back[c][i] = -1 } }
    // Soften the grid's steps a little.
    back = back.map { runningMean($0, gw, gh, radius: 1) }
    // The closing rides the brightest paper within its reach, a little above the paper's
    // usual level. Bring it down by the middle ratio of the paper cells to it (a few
    // percent at most), so that ordinary paper comes out at paper white, not under it.
    var ratios: [Double] = []
    ratios.reserveCapacity(paperCount)
    for i in 0..<count where paper[i] { ratios.append(grid.lum(i) / max(lumOf(back, i), 1)) }
    ratios.sort()
    let settle = min(1, max(0.95, ratios[ratios.count / 2]))
    for c in 0..<3 { for i in 0..<count where back[c][i] >= 0 { back[c][i] *= settle } }
    let backLum = (0..<count).map { back[0][$0] >= 0 ? lumOf(back, $0) : -1 }

    // The sheet's colour, and whether a modest change makes it neutral.
    report.spreadBeforePercent = (paperSpread(grid, paper: paper) * 10000).rounded() / 100
    guard let sheet = sheetColour(grid, paper: paper, light: backLum, share: options.whiteShare) else {
        return done("too little bare paper to go by")
    }
    let sheetLum = 0.299 * sheet[0] + 0.587 * sheet[1] + 0.114 * sheet[2]
    guard sheetLum > 0 else { return done("the paper reads black") }
    let lo = 1 / (1 + options.maxColourChange), hi = 1 + options.maxColourChange
    let gains = sheet.map { min(hi, max(lo, $0 > 0 ? sheetLum / $0 : hi)) }
    let colour = paperChroma((0..<3).map { sheet[$0] * gains[$0] }) <= options.neutralTolerance
    var levels: [Double] = []
    for i in 0..<count where paper[i] { levels.append(backLum[i]) }
    levels.sort()
    let own = levels[min(levels.count - 1, Int(Double(levels.count) * 0.9))]
    let target = colour ? options.paperWhite : min(options.paperWhite, own)

    // 6. Divide.
    let minG = options.minGain, maxG = options.maxGain
    let white = options.paperWhite, room = 254.5 - options.paperWhite
    let b0 = back[0], b1 = back[1], b2 = back[2]
    image.pixels.withUnsafeMutableBufferPointer { px in
        for y in 0..<h {
            let fy = (Double(y) + 0.5) / Double(cell) - 0.5
            let y0 = max(0, min(gh - 1, Int(fy.rounded(.down)))), y1 = min(gh - 1, y0 + 1)
            let ty = max(0, min(1, fy - Double(y0)))
            for x in 0..<w where !outside[y * w + x] {
                let fx = (Double(x) + 0.5) / Double(cell) - 0.5
                let x0 = max(0, min(gw - 1, Int(fx.rounded(.down)))), x1 = min(gw - 1, x0 + 1)
                let tx = max(0, min(1, fx - Double(x0)))
                // Corners with no background (far outside the page) take no part.
                var sum = 0.0, v0 = 0.0, v1 = 0.0, v2 = 0.0
                @inline(__always) func corner(_ j: Int, _ weight: Double) {
                    guard b0[j] >= 0 else { return }
                    sum += weight; v0 += weight * b0[j]; v1 += weight * b1[j]; v2 += weight * b2[j]
                }
                corner(y0 * gw + x0, (1 - tx) * (1 - ty)); corner(y0 * gw + x1, tx * (1 - ty))
                corner(y1 * gw + x0, (1 - tx) * ty); corner(y1 * gw + x1, tx * ty)
                guard sum > 0 else { continue }
                v0 /= sum; v1 /= sum; v2 /= sum
                let bl = 0.299 * v0 + 0.587 * v1 + 0.114 * v2
                guard bl > 1 else { continue }
                let g = min(maxG, max(minG, target / bl))
                let i = (y * w + x) * 3
                var r0 = Double(px[i]) * g, r1 = Double(px[i + 1]) * g, r2 = Double(px[i + 2]) * g
                if colour {
                    if v0 > 1 { r0 *= min(hi, max(lo, bl / v0)) }
                    if v1 > 1 { r1 *= min(hi, max(lo, bl / v1)) }
                    if v2 > 1 { r2 *= min(hi, max(lo, bl / v2)) }
                }
                // Brighter than paper white: squeezed into the room left under 255, all
                // three channels by the same factor so that the colour does not turn.
                let top = max(r0, max(r1, r2))
                if top > white, room > 0 {
                    let k = (white + room * (1 - exp((white - top) / room))) / top
                    r0 *= k; r1 *= k; r2 *= k
                }
                px[i] = UInt8(max(0, min(255, (r0 + 0.5).rounded(.down))))
                px[i + 1] = UInt8(max(0, min(255, (r1 + 0.5).rounded(.down))))
                px[i + 2] = UInt8(max(0, min(255, (r2 + 0.5).rounded(.down))))
            }
        }
    }
    report.applied = true
    report.colourCorrected = colour
    if colour { report.colourGains = gains.map { ($0 * 1000).rounded() / 1000 } }
    let again = pageGrid(image, outside: outside, cell: cell, percentile: options.percentile)
    report.spreadAfterPercent = (paperSpread(again, paper: paper) * 10000).rounded() / 100
    return done(colour ? nil : "the paper is coloured (or the page is a picture): its colour was left alone, only the brightness evened")
}
