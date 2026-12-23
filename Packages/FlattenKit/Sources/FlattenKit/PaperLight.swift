import Foundation

// The paper and the light on it: one estimate, read from a picture of a page alone.
//
// Bare paper has one colour all over a sheet, so the level bare paper shows at a place is
// a map of the light there (times the paper's colour). Every step that evens the light or
// sets something against the paper round it asks this one estimate: the looks (Clean
// colour, Greyscale and Black & white, PageLook.swift) on the flattened picture and on
// the plain one alike.
//
//   1. A grid of cells 1.5 mm across. In each, for each channel, a high percentile:
//      the paper, not the strokes on it.
//   2. Close the grid (running maximum, then minimum) over a few millimetres, so print
//      narrower than that (text, rules) is filled from the paper beside it.
//   3. Paper is the cells near the brightest paper round them and of its tint, and what
//      is reached from those by steps no steeper than a shadow's and without a change of
//      tint. The rest (a photo, a block of colour or grey, which begin with a sharp step)
//      takes its paper from the paper round it, so it is not divided away.
//
// The light evening of the flattening itself (`evenShading`, Shading.swift) is not this
// estimate: it models each panel of a folded page apart, from the fold model's creases,
// which a picture alone does not have. It runs first; this estimate reads what it left.

enum PaperLightLimits {
    /// Side of a paper cell, meters.
    static let cell = 0.0015
    /// The level of bare paper in a cell: this fraction of its pixels are darker.
    static let percentile = 0.9
    /// Print narrower than this is filled over when the paper is found, meters.
    static let kernel = 0.003
    /// How far round a cell the paper is looked for when the cell is a picture, meters.
    static let wide = 0.04
    /// A cell whose paper is darker than this share of the paper round it is a picture
    /// or a block of colour, not shadow, and is not divided away.
    static let contentShare = 0.85
    /// A shadow darkens by at most this share from one cell to the next ...
    static let shadowStep = 0.08
    /// ... never below this share of the paper round it ...
    static let deepestShadow = 0.5
    /// ... and changes the red or blue share of the light by at most this much a cell.
    static let shadowTint = 0.03
    /// Paper whose channels differ from its brightness by more than this is coloured
    /// paper and keeps its colour. So is paper whose green does not lie between its red
    /// and its blue: a lamp tints along warm to cool, pink or green paper does not.
    static let neutralPaper = 0.15
    /// The paper is found when at least one cell in this many is paper ...
    static let leastPaperShareInverse = 4
    /// ... and the sheet's bright level is at least this, grey levels: darker is not paper.
    static let darkestSheet = 100.0
}

/// The estimate: the level bare paper has at each place of the picture.
struct PaperLight {
    /// The grid: `gridWidth` × `gridHeight` cells of `cell` pixels.
    var gridWidth: Int, gridHeight: Int, cell: Int
    /// Three channels; per cell, the level bare paper has there (the light times the
    /// paper's colour). Under a photo or a block of colour it is the paper's round it.
    var level: [[Double]]
    /// Cells that are bare paper or print on it, in the light or in shadow.
    var isPaper: [Bool]
    /// Enough of the picture is paper, and light enough to be paper. When false the
    /// picture's light is left as it is.
    var found: Bool
    /// The sheet's colour: the middle of the brightest paper, per channel.
    var sheet: [Double]
    /// White or near-white paper (a lamp's tint counts as white); coloured paper is not.
    var neutral: Bool

    var sheetLuminance: Double { 0.299 * sheet[0] + 0.587 * sheet[1] + 0.114 * sheet[2] }

    /// The paper's level of each channel at a pixel, between the cells' middles.
    @inline(__always)
    func levels(x: Int, y: Int) -> (Double, Double, Double) {
        let (x0, x1, tx) = gridPlace(x, cell: cell, count: gridWidth)
        let (y0, y1, ty) = gridPlace(y, cell: cell, count: gridHeight)
        let w00 = (1 - tx) * (1 - ty), w10 = tx * (1 - ty), w01 = (1 - tx) * ty, w11 = tx * ty
        let i00 = y0 * gridWidth + x0, i10 = y0 * gridWidth + x1, i01 = y1 * gridWidth + x0, i11 = y1 * gridWidth + x1
        return (w00 * level[0][i00] + w10 * level[0][i10] + w01 * level[0][i01] + w11 * level[0][i11],
                w00 * level[1][i00] + w10 * level[1][i10] + w01 * level[1][i01] + w11 * level[1][i11],
                w00 * level[2][i00] + w10 * level[2][i10] + w01 * level[2][i01] + w11 * level[2][i11])
    }
}

/// Paper levels on a grid: per cell a high percentile of each channel.
struct PaperGrid {
    var gw: Int, gh: Int, cell: Int
    var v: [[Double]]   // three channels, gw × gh
    func lum(_ i: Int) -> Double { 0.299 * v[0][i] + 0.587 * v[1][i] + 0.114 * v[2][i] }
}

func paperLevelGrid(_ image: RGB8Image, cell: Int, percentile: Double) -> PaperGrid {
    let w = image.width, h = image.height
    let gw = (w + cell - 1) / cell, gh = (h + cell - 1) / cell
    var v = [[Double]](repeating: [Double](repeating: 0, count: gw * gh), count: 3)
    var hist = [Int](repeating: 0, count: 3 * 256)
    image.pixels.withUnsafeBufferPointer { p in
        for gy in 0..<gh { for gx in 0..<gw {
            for k in 0..<(3 * 256) { hist[k] = 0 }
            var n = 0
            for y in (gy * cell)..<min(h, gy * cell + cell) {
                var i = (y * w + gx * cell) * 3
                for _ in (gx * cell)..<min(w, gx * cell + cell) {
                    hist[Int(p[i])] += 1; hist[256 + Int(p[i + 1])] += 1; hist[512 + Int(p[i + 2])] += 1
                    i += 3; n += 1
                }
            }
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

/// A running maximum (or minimum) over a square of the given radius, separably.
func gridRunningExtreme(_ a: [Double], _ gw: Int, _ gh: Int, radius r: Int, maximum: Bool) -> [Double] {
    guard r > 0 else { return a }
    var mid = a
    for y in 0..<gh { for x in 0..<gw {
        var m = a[y * gw + x]
        for k in max(0, x - r)...min(gw - 1, x + r) {
            let q = a[y * gw + k]
            m = maximum ? max(m, q) : min(m, q)
        }
        mid[y * gw + x] = m
    } }
    var out = mid
    for y in 0..<gh { for x in 0..<gw {
        var m = mid[y * gw + x]
        for k in max(0, y - r)...min(gh - 1, y + r) {
            let q = mid[k * gw + x]
            m = maximum ? max(m, q) : min(m, q)
        }
        out[y * gw + x] = m
    } }
    return out
}

/// The mean over a square of the given radius.
func gridRunningMean(_ a: [Double], _ gw: Int, _ gh: Int, radius r: Int) -> [Double] {
    guard r > 0 else { return a }
    var sum = [Double](repeating: 0, count: (gw + 1) * (gh + 1))
    for y in 0..<gh {
        var rs = 0.0
        for x in 0..<gw {
            rs += a[y * gw + x]
            sum[(y + 1) * (gw + 1) + x + 1] = sum[y * (gw + 1) + x + 1] + rs
        }
    }
    var out = a
    for y in 0..<gh { for x in 0..<gw {
        let x0 = max(0, x - r), x1 = min(gw, x + r + 1), y0 = max(0, y - r), y1 = min(gh, y + r + 1)
        let s = sum[y1 * (gw + 1) + x1] - sum[y0 * (gw + 1) + x1] - sum[y1 * (gw + 1) + x0] + sum[y0 * (gw + 1) + x0]
        out[y * gw + x] = s / Double((x1 - x0) * (y1 - y0))
    } }
    return out
}

/// Bilinear weights of a pixel's place on a grid of cells of `cell` pixels.
@inline(__always)
func gridPlace(_ p: Int, cell: Int, count: Int) -> (Int, Int, Double) {
    let f = (Double(p) + 0.5) / Double(cell) - 0.5
    let a = max(0, min(count - 1, Int(f.rounded(.down))))
    let b = min(count - 1, a + 1)
    return (a, b, max(0, min(1, f - Double(a))))
}

/// The one estimate of the paper and the light on it (see the head of this file).
func estimatePaperLight(_ image: RGB8Image, pixelsPerMeter ppm: Double) -> PaperLight {
    let cell = max(2, Int((PaperLightLimits.cell * ppm).rounded()))
    let grid = paperLevelGrid(image, cell: cell, percentile: PaperLightLimits.percentile)
    let gw = grid.gw, gh = grid.gh, count = gw * gh

    // Close: print narrower than the kernel is filled from the paper beside it.
    let r = max(1, Int((PaperLightLimits.kernel / 2 * ppm / Double(cell)).rounded(.up)))
    var back = (0..<3).map { c in
        gridRunningExtreme(gridRunningExtreme(grid.v[c], gw, gh, radius: r, maximum: true),
                           gw, gh, radius: r, maximum: false)
    }
    func lumOf(_ b: [[Double]], _ i: Int) -> Double { 0.299 * b[0][i] + 0.587 * b[1][i] + 0.114 * b[2][i] }

    // Pictures and blocks of colour: far darker than the paper round them. Their paper
    // is taken from round them, so they are not divided away.
    let rw = max(r + 1, Int((PaperLightLimits.wide / 2 * ppm / Double(cell)).rounded(.up)))
    let around = (0..<3).map { c in
        gridRunningMean(gridRunningExtreme(back[c], gw, gh, radius: rw, maximum: true), gw, gh, radius: rw)
    }
    // Paper, and the shadows on it: the clearest paper (near the brightest round it, and
    // of its tint: a highlighter band is as bright as paper but not of its tint), and
    // what is reached from it by steps no steeper than a shadow's, without a change of
    // tint. A photo or a block
    // of colour or grey begins with a sharp step and is not reached.
    let lumBack = (0..<count).map { lumOf(back, $0) }
    func share(_ i: Int, _ c: Int) -> Double { lumBack[i] > 1 ? back[c][i] / lumBack[i] : 1 }
    var isPaper = [Bool](repeating: false, count: count)
    var queue: [Int] = []
    func aroundShare(_ i: Int, _ c: Int) -> Double {
        let l = lumOf(around, i)
        return l > 1 ? around[c][i] / l : 1
    }
    for i in 0..<count where lumBack[i] >= PaperLightLimits.contentShare * lumOf(around, i)
        && abs(share(i, 0) - aroundShare(i, 0)) <= 2 * PaperLightLimits.shadowTint
        && abs(share(i, 2) - aroundShare(i, 2)) <= 2 * PaperLightLimits.shadowTint {
        isPaper[i] = true
        queue.append(i)
    }
    var head = 0
    while head < queue.count {
        let i = queue[head]
        head += 1
        let x = i % gw, y = i / gw
        for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
            let xx = x + dx, yy = y + dy
            guard xx >= 0, yy >= 0, xx < gw, yy < gh else { continue }
            let j = yy * gw + xx
            guard !isPaper[j], lumBack[j] >= lumBack[i] * (1 - PaperLightLimits.shadowStep),
                  lumBack[j] >= PaperLightLimits.deepestShadow * lumOf(around, j),
                  abs(share(j, 0) - share(i, 0)) <= PaperLightLimits.shadowTint,
                  abs(share(j, 2) - share(i, 2)) <= PaperLightLimits.shadowTint else { continue }
            isPaper[j] = true
            queue.append(j)
        }
    }
    var paperCells = 0
    for i in 0..<count {
        if isPaper[i] {
            paperCells += 1
        } else {
            for c in 0..<3 { back[c][i] = around[c][i] }
        }
    }
    back = back.map { gridRunningMean($0, gw, gh, radius: 1) }

    // The paper must be there, and light enough to be paper.
    var levels = (0..<count).map { lumOf(back, $0) }
    levels.sort()
    let sheetLevel = levels[min(count - 1, Int(Double(count) * 0.9))]
    let found = paperCells * PaperLightLimits.leastPaperShareInverse >= count && sheetLevel >= PaperLightLimits.darkestSheet

    // The sheet's colour: the middle of the brightest paper.
    var sheet = [0.0, 0.0, 0.0]
    let bright = (0..<count).filter { lumOf(back, $0) >= levels[count / 2] }
    for c in 0..<3 {
        let s = bright.map { back[c][$0] }.sorted()
        sheet[c] = s.isEmpty ? sheetLevel : s[s.count / 2]
    }
    let sheetLum = 0.299 * sheet[0] + 0.587 * sheet[1] + 0.114 * sheet[2]
    let greenBetween = (sheet[1] - min(sheet[0], sheet[2])) >= -0.02 * sheetLum
        && (max(sheet[0], sheet[2]) - sheet[1]) >= -0.02 * sheetLum
    let neutral = sheetLum > 0 && greenBetween
        && sheet.allSatisfy { abs($0 / sheetLum - 1) <= PaperLightLimits.neutralPaper }
    return PaperLight(gridWidth: gw, gridHeight: gh, cell: cell, level: back, isPaper: isPaper, found: found,
                      sheet: sheet, neutral: neutral)
}
