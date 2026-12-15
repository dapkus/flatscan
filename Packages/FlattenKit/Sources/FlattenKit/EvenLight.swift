import Foundation

// Evening the light on a flattened page, finely, and setting its white.
//
// Shading.swift evens the light panel by panel with a smooth surface: right for the
// broad gradient of a room, too stiff for the shadow of a hand or the patchwork light on
// wrinkled paper. This pass is local. Think of lifting the ink off the page: what is
// left is the paper as the light fell on it. Divide the photo by that and the light
// cancels; the ink stays.
//
//   1. Lay a fine grid over the picture. In each cell take a high percentile of every
//      colour channel: paper, not the thin strokes of print on it.
//   2. Close the grid (a running maximum, then a running minimum): dark things narrower
//      than the kernel, such as a bold heading or a rule, are filled from the paper
//      beside them. Shadows are wider and stay.
//   3. What is still far darker than the paper around it, or of another tint, is a
//      picture or a block of colour, not a shadow. Its background is filled in from the
//      paper round it, so it is not divided away.
//   4. Divide every pixel by the background at its place.
//   5. The white point: the brightest paper is taken to be the sheet's own colour. If a
//      modest change (a third at most) makes it neutral, the page is white paper under
//      tinted light and each channel is divided by its own background, which takes out
//      the cast. If not, the paper is coloured: only the brightness is evened and the
//      colour is left alone.
//
// Nothing here knows what is printed on the page.

public struct EvenLightOptions {
    public var enabled = false
    /// Side of a grid cell, meters.
    public var cell = 0.002
    /// The level of bare paper in a cell: this fraction of its pixels are darker.
    public var percentile = 0.9
    /// Dark things narrower than this are print and are filled over, meters. A few text heights.
    public var kernel = 0.008
    /// How far round a cell its surroundings reach, meters.
    public var wide = 0.05
    /// A background this share of its surroundings or darker is a picture, not a shadow.
    public var contentShare = 0.5
    /// And so is one whose red or blue share differs from its surroundings' by this much.
    public var contentTint = 0.10
    /// When less than this share of the page is bare paper, nothing is done.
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

public struct EvenLightReport: Codable, Equatable {
    /// Whether the brightness was evened, and whether the colour was corrected too.
    public var applied: Bool
    public var colourCorrected: Bool
    /// Why something was not done; nil when all of it was.
    public var reason: String? = nil
    /// What each channel of the paper was multiplied by against its brightness (red,
    /// green, blue); all 1 when the colour was left alone.
    public var colourGains: [Double] = [1, 1, 1]
    /// How uneven the bare paper's brightness is over the page: its standard deviation
    /// as a percentage of its mean, before and after.
    public var spreadBeforePercent: Double = 0
    public var spreadAfterPercent: Double = 0
    /// How far the paper is from neutral: the largest difference of a channel from its
    /// brightness, percent, before and after.
    public var chromaBeforePercent: Double = 0
    public var chromaAfterPercent: Double = 0
    /// Share of the page taken for pictures or blocks of colour and left out of the measure.
    public var contentShare: Double = 0
    public var seconds: Double = 0

    public var plainWords: String {
        guard applied else { return "light not evened: \(reason ?? "no reason given")" }
        var s = "light evened finely: paper's brightness varied by \(spreadBeforePercent)% of its mean, now \(spreadAfterPercent)%"
        if colourCorrected {
            s += "; white point set (paper was \(chromaBeforePercent)% off neutral, now \(chromaAfterPercent)%; channel gains \(colourGains))"
        } else {
            s += "; colour left alone (\(reason ?? "paper not near white"))"
        }
        return s + "; \(Int((contentShare * 100).rounded()))% of the page taken for pictures; \(seconds) s"
    }
}

/// The grid of paper levels: per cell a high percentile of each channel, or nil where
/// too few of its pixels belong to the page.
private struct PaperGrid {
    var gw: Int, gh: Int, cell: Int
    var v: [[Double]]          // three channels, gw × gh; -1 where not known
    func lum(_ i: Int) -> Double { 0.299 * v[0][i] + 0.587 * v[1][i] + 0.114 * v[2][i] }
}

private func isIgnored(_ p: UnsafeBufferPointer<UInt8>, _ i: Int, _ ignore: [(UInt8, UInt8, UInt8)]) -> Bool {
    for c in ignore where p[i] == c.0 && p[i + 1] == c.1 && p[i + 2] == c.2 { return true }
    return false
}

private func paperGrid(_ image: RGB8Image, cell: Int, percentile: Double,
                       ignore: [(UInt8, UInt8, UInt8)]) -> PaperGrid {
    let w = image.width, h = image.height
    let gw = (w + cell - 1) / cell, gh = (h + cell - 1) / cell
    var v = [[Double]](repeating: [Double](repeating: -1, count: gw * gh), count: 3)
    image.pixels.withUnsafeBufferPointer { p in
        var hist = [[Int]](repeating: [Int](repeating: 0, count: 256), count: 3)
        for gy in 0..<gh { for gx in 0..<gw {
            for c in 0..<3 { for k in 0..<256 { hist[c][k] = 0 } }
            var n = 0, total = 0
            for y in (gy * cell)..<min(h, gy * cell + cell) {
                for x in (gx * cell)..<min(w, gx * cell + cell) {
                    let i = (y * w + x) * 3
                    total += 1
                    if isIgnored(p, i, ignore) { continue }
                    n += 1
                    hist[0][Int(p[i])] += 1; hist[1][Int(p[i + 1])] += 1; hist[2][Int(p[i + 2])] += 1
                }
            }
            guard n * 10 >= total * 3, n > 0 else { continue }
            let want = max(1, Int((Double(n) * (1 - percentile)).rounded(.up)))
            for c in 0..<3 {
                var seen = 0, k = 255
                while k > 0 { seen += hist[c][k]; if seen >= want { break }; k -= 1 }
                v[c][gy * gw + gx] = Double(k)
            }
        } }
    }
    return PaperGrid(gw: gw, gh: gh, cell: cell, v: v)
}

/// A running maximum (or minimum) over a square of the given radius; cells not known
/// (negative) take no part and stay unknown unless a known one is in reach.
private func runningExtreme(_ a: [Double], _ gw: Int, _ gh: Int, radius r: Int, maximum: Bool) -> [Double] {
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
private func runningMean(_ a: [Double], _ gw: Int, _ gh: Int, radius r: Int) -> [Double] {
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
private func sheetColour(_ grid: PaperGrid, paper: [Bool], light: [Double]?, share: Double) -> [Double]? {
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

private func chroma(_ p: [Double]) -> Double {
    let l = 0.299 * p[0] + 0.587 * p[1] + 0.114 * p[2]
    guard l > 0 else { return 0 }
    return p.map { abs($0 / l - 1) }.max() ?? 0
}

private func spread(_ grid: PaperGrid, paper: [Bool]) -> Double {
    var s = 0.0, s2 = 0.0, n = 0.0
    for i in 0..<(grid.gw * grid.gh) where paper[i] && grid.v[0][i] >= 0 {
        let l = grid.lum(i)
        s += l; s2 += l * l; n += 1
    }
    guard n > 1, s > 0 else { return 0 }
    let mean = s / n
    return max(0, s2 / n - mean * mean).squareRoot() / mean
}

/// Evens the light on a flattened page, in place, and sets its white. Pixels of exactly
/// an `ignore` colour (the white or grey painted round the page) are neither measured
/// nor changed.
@discardableResult
public func evenLight(_ image: inout RGB8Image, pixelsPerMeter: Double,
                      ignore: [(UInt8, UInt8, UInt8)] = [], options: EvenLightOptions = EvenLightOptions()) -> EvenLightReport {
    let start = ProcessInfo.processInfo.systemUptime
    var report = EvenLightReport(applied: false, colourCorrected: false)
    func done(_ why: String?) -> EvenLightReport {
        report.reason = why
        report.seconds = ((ProcessInfo.processInfo.systemUptime - start) * 1000).rounded() / 1000
        return report
    }
    let w = image.width, h = image.height
    guard w > 16, h > 16, pixelsPerMeter > 0 else { return done("the picture is too small") }
    let cell = max(2, Int((options.cell * pixelsPerMeter).rounded()))
    let grid = paperGrid(image, cell: cell, percentile: options.percentile, ignore: ignore)
    let gw = grid.gw, gh = grid.gh, count = gw * gh
    let known = (0..<count).filter { grid.v[0][$0] >= 0 }.count
    guard known >= 16 else { return done("too little of the picture is page") }

    // 2. Close: print narrower than the kernel is filled from the paper beside it.
    let r = max(1, Int((options.kernel / 2 * pixelsPerMeter / Double(cell)).rounded(.up)))
    var back = (0..<3).map { c -> [Double] in
        let up = runningExtreme(grid.v[c], gw, gh, radius: r, maximum: true)
        return runningExtreme(up, gw, gh, radius: r, maximum: false)
    }
    func lumOf(_ b: [[Double]], _ i: Int) -> Double { 0.299 * b[0][i] + 0.587 * b[1][i] + 0.114 * b[2][i] }

    // 3. Pictures and blocks of colour: far darker than their surroundings, or of another tint.
    let rw = max(r + 1, Int((options.wide / 2 * pixelsPerMeter / Double(cell)).rounded(.up)))
    let around = (0..<3).map { c in
        runningMean(runningExtreme(back[c], gw, gh, radius: rw, maximum: true), gw, gh, radius: rw)
    }
    var content = [Bool](repeating: false, count: count)
    for i in 0..<count where back[0][i] >= 0 && around[0][i] >= 0 {
        let l = lumOf(back, i), la = lumOf(around, i)
        guard la > 0 else { continue }
        if l < options.contentShare * la { content[i] = true; continue }
        guard l > 0 else { content[i] = true; continue }
        let dr = abs(back[0][i] / l - around[0][i] / la), db = abs(back[2][i] / l - around[2][i] / la)
        if max(dr, db) > options.contentTint { content[i] = true }
    }
    // A cell beside a picture is partly picture.
    var grown = content
    for y in 0..<gh { for x in 0..<gw where content[y * gw + x] {
        for dy in -1...1 { for dx in -1...1 {
            let xx = x + dx, yy = y + dy
            if xx >= 0, yy >= 0, xx < gw, yy < gh { grown[yy * gw + xx] = true }
        } }
    } }
    content = grown
    var paper = [Bool](repeating: false, count: count)
    var paperCount = 0
    for i in 0..<count where back[0][i] >= 0 && grid.v[0][i] >= 0 && !content[i] { paper[i] = true; paperCount += 1 }
    report.contentShare = ((1 - Double(paperCount) / Double(known)) * 1000).rounded() / 1000
    guard Double(paperCount) >= options.minPaper * Double(known) else {
        return done("too little bare paper to go by (a page printed all over)")
    }

    // Fill the background across pictures and unknown cells from the paper round them:
    // ring by ring inward, then relaxed so no seam shows.
    var filled = paper
    var hole = (0..<count).filter { !paper[$0] }
    while !hole.isEmpty {
        var next: [Int] = [], set: [(Int, [Double])] = []
        for i in hole {
            let x = i % gw, y = i / gw
            var s = [0.0, 0.0, 0.0], n = 0.0
            for dy in -1...1 { for dx in -1...1 {
                let xx = x + dx, yy = y + dy
                guard xx >= 0, yy >= 0, xx < gw, yy < gh, filled[yy * gw + xx] else { continue }
                for c in 0..<3 { s[c] += back[c][yy * gw + xx] }
                n += 1
            } }
            if n > 0 { set.append((i, s.map { $0 / n })) } else { next.append(i) }
        }
        if set.isEmpty { break }
        for (i, v) in set { for c in 0..<3 { back[c][i] = v[c] }; filled[i] = true }
        hole = next
    }
    let holes = (0..<count).filter { !paper[$0] && filled[$0] }
    if !holes.isEmpty {
        for _ in 0..<40 {
            for i in holes {
                let x = i % gw, y = i / gw
                var s = [0.0, 0.0, 0.0], n = 0.0
                for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                    let xx = x + dx, yy = y + dy
                    guard xx >= 0, yy >= 0, xx < gw, yy < gh, filled[yy * gw + xx] else { continue }
                    for c in 0..<3 { s[c] += back[c][yy * gw + xx] }
                    n += 1
                }
                if n > 0 { for c in 0..<3 { back[c][i] = s[c] / n } }
            }
        }
    }
    // Soften the grid's steps a little.
    back = back.map { runningMean($0, gw, gh, radius: 1) }
    let backLum = (0..<count).map { back[0][$0] >= 0 ? lumOf(back, $0) : -1 }

    // 5. The sheet's colour, and whether a modest change makes it neutral.
    report.spreadBeforePercent = (spread(grid, paper: paper) * 10000).rounded() / 100
    guard let sheet = sheetColour(grid, paper: paper, light: backLum, share: options.whiteShare) else {
        return done("too little bare paper to go by")
    }
    let sheetLum = 0.299 * sheet[0] + 0.587 * sheet[1] + 0.114 * sheet[2]
    guard sheetLum > 0 else { return done("the paper reads black") }
    report.chromaBeforePercent = (chroma(sheet) * 10000).rounded() / 100
    let lo = 1 / (1 + options.maxColourChange), hi = 1 + options.maxColourChange
    let wanted = sheet.map { $0 > 0 ? sheetLum / $0 : hi }
    let gains = wanted.map { min(hi, max(lo, $0)) }
    let after = (0..<3).map { sheet[$0] * gains[$0] }
    let colour = chroma(after) <= options.neutralTolerance
    var colourWhy: String?
    if !colour {
        colourWhy = "the paper is coloured (or the page is a picture): its colour was left alone, only the brightness evened"
    }
    // What bare paper is brought to: white for white paper; a coloured sheet keeps its own level.
    var levels: [Double] = []
    for i in 0..<count where paper[i] { levels.append(backLum[i]) }
    levels.sort()
    let own = levels.isEmpty ? options.paperWhite : levels[min(levels.count - 1, Int(Double(levels.count) * 0.9))]
    let target = colour ? options.paperWhite : min(options.paperWhite, own)

    // 4. Divide.
    let minG = options.minGain, maxG = options.maxGain
    image.pixels.withUnsafeMutableBufferPointer { px in
        let ro = UnsafeBufferPointer(px)
        for y in 0..<h {
            let fy = (Double(y) + 0.5) / Double(cell) - 0.5
            let y0 = max(0, min(gh - 1, Int(fy.rounded(.down)))), y1 = min(gh - 1, y0 + 1)
            let ty = max(0, min(1, fy - Double(y0)))
            for x in 0..<w {
                let i = (y * w + x) * 3
                if !ignore.isEmpty, isIgnored(ro, i, ignore) { continue }
                let fx = (Double(x) + 0.5) / Double(cell) - 0.5
                let x0 = max(0, min(gw - 1, Int(fx.rounded(.down)))), x1 = min(gw - 1, x0 + 1)
                let tx = max(0, min(1, fx - Double(x0)))
                let i00 = y0 * gw + x0, i10 = y0 * gw + x1, i01 = y1 * gw + x0, i11 = y1 * gw + x1
                // Unknown corners (far outside the page) take no part.
                var ws = [(1 - tx) * (1 - ty), tx * (1 - ty), (1 - tx) * ty, tx * ty]
                let ids = [i00, i10, i01, i11]
                var sum = 0.0
                for k in 0..<4 { if back[0][ids[k]] < 0 { ws[k] = 0 }; sum += ws[k] }
                guard sum > 0 else { continue }
                var b = [0.0, 0.0, 0.0]
                for k in 0..<4 where ws[k] > 0 { for c in 0..<3 { b[c] += ws[k] / sum * back[c][ids[k]] } }
                let bl = 0.299 * b[0] + 0.587 * b[1] + 0.114 * b[2]
                guard bl > 1 else { continue }
                let g = min(maxG, max(minG, target / bl))
                for c in 0..<3 {
                    var gc = g
                    if colour, b[c] > 1 { gc = g * min(hi, max(lo, bl / b[c])) }
                    px[i + c] = UInt8(max(0, min(255, (Double(px[i + c]) * gc).rounded())))
                }
            }
        }
    }
    report.applied = true
    report.colourCorrected = colour
    if colour { report.colourGains = gains.map { ($0 * 1000).rounded() / 1000 } }

    let again = paperGrid(image, cell: cell, percentile: options.percentile, ignore: ignore)
    report.spreadAfterPercent = (spread(again, paper: paper) * 10000).rounded() / 100
    if let s = sheetColour(again, paper: paper, light: nil, share: options.whiteShare) {
        report.chromaAfterPercent = (chroma(s) * 10000).rounded() / 100
    }
    return done(colourWhy)
}
