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
//   3. Paper is followed from the clear paper (the cells near the sheet's lit level,
//      the bright end of the whole grid, and of its tint), from cell to
//      cell: by steps no steeper than a shadow's, and, where the level or the tint
//      changes by more than the paper's own unevenness, only along a slope, three
//      changes in a row the same way. A cast shadow and a band of tinted light have
//      soft edges and are followed. A photo, a block of colour or grey and a pale
//      printed tint begin with a step on level ground, which is not crossed. Where two
//      pieces found so meet at such a step, the one that is darker (or further from the
//      sheet's tint) along most of its outline, or most of the part of it that meets
//      paper if that is a side of four or more, is printed on the other, however wide.
//      Pale parts of a picture can pass all this: as bright as paper, and joined to the
//      margin where the picture fades into it. So the ground is also cut at every
//      level: a patch darker than a level, with steps along most of its whole outline
//      (`printedOutline`), is a printed thing with all that is in it. A shadow's outline is a
//      slope at every level, and a patch that runs off the picture is not judged.
//      A piece as large as a page is a page: only a part of it is ever taken for a
//      picture's, and only where the patch is mostly things that are not paper and the
//      part is cut from the rest of its page mostly by steps. A crumpled sheet's facets
//      and the shade beside a gutter fail that.
//   4. What is not paper takes its level from the paper round it, ring by ring outward,
//      so it is set against its paper and not divided away. Ink only takes light away:
//      where it is brighter than that level, the paper there is at least as bright.
//
// What this cannot tell: a shadow with an edge sharper than about three cells (5 mm)
// reads as something printed and is left as it is; a printed tint that fades in over
// more than that reads as shade and is evened away; so does the pale ground of a
// photograph that runs off the page's edges.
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
    /// In Black & white's own threshold: how far round a picture its paper is looked for, meters.
    static let wide = 0.04
    /// The sheet's lit level: this share of the closed cells are darker.
    static let litShare = 0.9
    /// The sheet's tint is the middle tint of the cells at this share of the lit level or more.
    static let litBand = 0.9
    /// In Black & white's own threshold: a cell darker than this share of the paper
    /// round it is a picture.
    static let contentShare = 0.85
    /// A cell at this share of the sheet's lit level or more, and of its tint, is clear
    /// paper, from which the paper is followed into shade.
    static let clearShare = 0.85
    /// A piece of paper that meets brighter paper at a step along more than this share
    /// of its outline is something printed on that paper.
    static let enclosedShare = 0.5
    /// A patch darker than its ground is a printed thing when at least this share of its
    /// outline is a step. A picture may fade into its margin on one side of its four; a
    /// shadow has a slope all round.
    static let printedOutline = 0.7
    /// A piece is judged by its meeting with paper alone when it is the lesser there along
    /// at least this share of its outline: a side of four. A touch at a corner says nothing.
    static let oneSide = 0.25
    /// A shadow darkens by at most this share from one cell to the next ...
    static let shadowStep = 0.08
    /// ... never below this share of the sheet's lit level ...
    static let deepestShadow = 0.5
    /// A change of level from one cell to the next up to this share is taken as it comes:
    /// the paper's own unevenness. A larger one must be part of a slope ...
    static let levelStep = 0.03
    /// ... three changes in a row the same way, the others this share of it at least.
    /// A step or two on level ground is the edge of something printed.
    static let slopeShare = 0.4
    /// The same for the tint: a change of the red or blue share up to this is taken as
    /// it comes, a larger one must be part of a slope.
    static let tintStep = 0.012
    /// However the light is tinted, paper's red and blue share stay within this of the
    /// lit sheet's. Further off is colour: a yellow panel, a highlighter band.
    static let mostTint = 0.3
    /// The fewest cells that are not flat fill for there to be anything to estimate, and
    /// the fewest in a patch for its outline to say anything.
    static let leastCells = 16
    /// ... and changes the red or blue share of the light by at most this much a cell.
    static let shadowTint = 0.03
    /// Paper whose channels differ from its brightness by more than this is coloured
    /// paper and keeps its colour. So is paper whose green does not lie between its red
    /// and its blue: a lamp tints along warm to cool, pink or green paper does not.
    static let neutralPaper = 0.15
    /// The paper is found when at least one cell in this many looks like paper, the pale
    /// parts of pictures on it included (a page that is mostly a photograph still has its
    /// margins). A single piece that large is a page, one of a book's two, and is never a
    /// thing printed ...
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
    /// Cells of one flat colour, every pixel the same: painted, not photographed.
    var flat: [Bool]
    func lum(_ i: Int) -> Double { 0.299 * v[0][i] + 0.587 * v[1][i] + 0.114 * v[2][i] }
}

func paperLevelGrid(_ image: RGB8Image, cell: Int, percentile: Double) -> PaperGrid {
    let w = image.width, h = image.height
    let gw = (w + cell - 1) / cell, gh = (h + cell - 1) / cell
    var v = [[Double]](repeating: [Double](repeating: 0, count: gw * gh), count: 3)
    var hist = [Int](repeating: 0, count: 3 * 256)
    var flat = [Bool](repeating: false, count: gw * gh)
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
            var oneLevel = true
            for c in 0..<3 {
                var seen = 0, k = 255
                while k > 0 { seen += hist[c * 256 + k]; if seen >= want { break }; k -= 1 }
                v[c][gy * gw + gx] = Double(k)
                // Every pixel at the cell's top level, or one under it.
                if hist[c * 256 + k] + (k > 0 ? hist[c * 256 + k - 1] : 0) + (k < 255 ? hist[c * 256 + k + 1] : 0) < n { oneLevel = false }
            }
            flat[gy * gw + gx] = oneLevel
        } }
    }
    return PaperGrid(gw: gw, gh: gh, cell: cell, v: v, flat: flat)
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

    // The sheet's paper in full light: the bright end of the closed grid, and its tint.
    // Cells painted one flat colour (the fill outside a trimmed page) are no witness.
    let lumBack = (0..<count).map { lumOf(back, $0) }
    func share(_ i: Int, _ c: Int) -> Double { lumBack[i] > 1 ? back[c][i] / lumBack[i] : 1 }
    let textured = (0..<count).filter { !grid.flat[$0] }
    guard textured.count >= PaperLightLimits.leastCells else {
        return PaperLight(gridWidth: gw, gridHeight: gh, cell: cell, level: back,
                          isPaper: [Bool](repeating: false, count: count), found: false,
                          sheet: [0, 0, 0], neutral: false)
    }
    let byLevel = textured.map { lumBack[$0] }.sorted()
    let litLevel = byLevel[min(byLevel.count - 1, Int(Double(byLevel.count) * PaperLightLimits.litShare))]
    let lit = textured.filter { lumBack[$0] >= PaperLightLimits.litBand * litLevel }
    func middle(_ v: [Double]) -> Double { let s = v.sorted(); return s.isEmpty ? 1 : s[s.count / 2] }
    let litRed = middle(lit.map { share($0, 0) }), litBlue = middle(lit.map { share($0, 2) })

    // Paper, and the shadows on it. Paper is followed from cell to cell: by steps no
    // steeper than a shadow's, and, where the level or the tint changes by more than
    // the paper's own unevenness, only along a slope, as across a shadow's soft edge.
    // A photo, a block of colour and a pale printed tint all begin with a step on level
    // ground, which is not crossed, however wide they are.
    let levelStep = Maths.log(1 + PaperLightLimits.levelStep)
    /// The change of the paper's level from one cell to the next, as a log ratio.
    func change(_ from: Int, _ to: Int) -> Double { Maths.log(max(1, lumBack[to]) / max(1, lumBack[from])) }
    func redChange(_ from: Int, _ to: Int) -> Double { share(to, 0) - share(from, 0) }
    func blueChange(_ from: Int, _ to: Int) -> Double { share(to, 2) - share(from, 2) }
    /// How far a cell's tint is from the lit sheet's.
    func tintOff(_ i: Int) -> Double { max(abs(share(i, 0) - litRed), abs(share(i, 2) - litBlue)) }
    /// Whether the paper at cell `i` goes on into `j`, the next cell by (dx, dy).
    func goesOn(_ i: Int, _ j: Int, _ dx: Int, _ dy: Int) -> Bool {
        guard lumBack[j] >= lumBack[i] * (1 - PaperLightLimits.shadowStep),
              lumBack[j] >= PaperLightLimits.deepestShadow * litLevel,
              abs(redChange(i, j)) <= PaperLightLimits.shadowTint,
              abs(blueChange(i, j)) <= PaperLightLimits.shadowTint,
              tintOff(j) <= PaperLightLimits.mostTint else { return false }
        let x = i % gw, y = i / gw
        func along(_ k: Int) -> Int? {
            let px = x + k * dx, py = y + k * dy
            return px >= 0 && py >= 0 && px < gw && py < gh ? py * gw + px : nil
        }
        // A slope, not a step: three changes in a row along the line go the same way,
        // each a fair share of this one. The edge of something printed is over within
        // a cell or two, at whatever angle it crosses the grid.
        func onASlope(_ change: (Int, Int) -> Double, free: Double) -> Bool {
            let step = change(i, j)
            guard abs(step) > free else { return true }
            func same(_ k: Int) -> Bool {
                guard let from = along(k), let to = along(k + 1) else { return false }
                return change(from, to) / step >= PaperLightLimits.slopeShare
            }
            return (same(-2) && same(-1)) || (same(-1) && same(1)) || (same(1) && same(2))
        }
        return onASlope(change, free: levelStep)
            && onASlope(redChange, free: PaperLightLimits.tintStep)
            && onASlope(blueChange, free: PaperLightLimits.tintStep)
    }
    // It is followed from the clear paper: the cells near the sheet's lit level and of
    // its tint (a highlighter band is as bright as paper but not of its tint).
    var isPaper = [Bool](repeating: false, count: count)
    var queue: [Int] = []
    for i in textured where lumBack[i] >= PaperLightLimits.clearShare * litLevel
        && tintOff(i) <= 2 * PaperLightLimits.shadowTint {
        isPaper[i] = true
        queue.append(i)
    }
    let four = [(-1, 0), (1, 0), (0, -1), (0, 1)]
    var head = 0
    while head < queue.count {
        let i = queue[head]
        head += 1
        let x = i % gw, y = i / gw
        for (dx, dy) in four {
            let xx = x + dx, yy = y + dy
            guard xx >= 0, yy >= 0, xx < gw, yy < gh else { continue }
            let j = yy * gw + xx
            guard !isPaper[j], goesOn(i, j, dx, dy) else { continue }
            isPaper[j] = true
            queue.append(j)
        }
    }
    // A pale printed tint in the brightest light is as bright as clear paper in less. So
    // the pieces are told apart: cells the paper goes on between are one piece, and where two pieces meet
    // at a step, the darker one, or the one further from the sheet's tint, is the
    // lesser. A piece that is the lesser along most of its outline lies printed on the
    // paper; a page beside a brighter page is the lesser only where the two touch.
    var piece = [Int](repeating: -1, count: count)
    var pieces = 0
    for start in 0..<count where isPaper[start] && piece[start] < 0 {
        piece[start] = pieces
        queue = [start]
        head = 0
        while head < queue.count {
            let i = queue[head]
            head += 1
            let x = i % gw, y = i / gw
            for (dx, dy) in four {
                let xx = x + dx, yy = y + dy
                guard xx >= 0, yy >= 0, xx < gw, yy < gh else { continue }
                let j = yy * gw + xx
                guard isPaper[j], piece[j] < 0, goesOn(i, j, dx, dy) || goesOn(j, i, -dx, -dy) else { continue }
                piece[j] = pieces
                queue.append(j)
            }
        }
        pieces += 1
    }
    var lesser = [Int](repeating: 0, count: pieces), outline = [Int](repeating: 0, count: pieces)
    // The same against paper alone: where a piece meets a picture its outline says nothing.
    var lesserToPaper = [Int](repeating: 0, count: pieces), toPaper = [Int](repeating: 0, count: pieces)
    var size = [Int](repeating: 0, count: pieces)
    for i in 0..<count where isPaper[i] {
        let x = i % gw, y = i / gw
        size[piece[i]] += 1
        for (dx, dy) in four {
            let xx = x + dx, yy = y + dy
            guard xx >= 0, yy >= 0, xx < gw, yy < gh, isPaper[yy * gw + xx] else { outline[piece[i]] += 1; continue }
            let j = yy * gw + xx
            guard piece[j] != piece[i] else { continue }
            outline[piece[i]] += 1
            if !grid.flat[j] { toPaper[piece[i]] += 1 }
            let step = change(j, i)
            if step < -levelStep || (step <= levelStep && tintOff(i) > tintOff(j) + PaperLightLimits.tintStep) {
                lesser[piece[i]] += 1
                if !grid.flat[j] { lesserToPaper[piece[i]] += 1 }
            }
        }
    }
    // Paper, and the pale parts of pictures on it: what there is of light, untinted ground.
    var looksLikePaper = 0
    func isPage(_ p: Int) -> Bool { size[p] * PaperLightLimits.leastPaperShareInverse >= count }
    /// Whether a piece is printed on the paper it meets, going by that meeting alone.
    func besidePaper(_ p: Int) -> Bool {
        size[p] >= PaperLightLimits.leastCells && !isPage(p)
            && Double(lesserToPaper[p]) > PaperLightLimits.enclosedShare * Double(toPaper[p])
            && Double(lesserToPaper[p]) >= PaperLightLimits.oneSide * Double(outline[p])
    }
    let printed = printedPatches(level: lumBack, flat: grid.flat, gw: gw, gh: gh, litLevel: litLevel,
                                 piece: piece, pages: (0..<pieces).filter(isPage), size: size) { i, j, dx, dy in
        // Only a step in level bounds a dark patch: pale coloured ground whose tint drifts
        // from cell to cell is still one level.
        abs(change(i, j)) <= levelStep || goesOn(i, j, dx, dy) || goesOn(j, i, -dx, -dy)
    }
    for i in 0..<count where isPaper[i] {
        let p = piece[i]
        if Double(lesser[p]) > PaperLightLimits.enclosedShare * Double(outline[p]) { isPaper[i] = false; continue }
        looksLikePaper += 1
        if printed[i] || besidePaper(p) { isPaper[i] = false }
    }
    // The scraps along a printed thing's edge, too small to be judged, go with it.
    var scrapOfPrint = [Bool](repeating: false, count: pieces)
    for i in 0..<count where piece[i] >= 0 && size[piece[i]] < PaperLightLimits.leastCells {
        let x = i % gw, y = i / gw
        for (dx, dy) in [(0, 0)] + four {
            let xx = x + dx, yy = y + dy
            guard xx >= 0, yy >= 0, xx < gw, yy < gh else { continue }
            let j = yy * gw + xx
            if printed[j] || (piece[j] >= 0 && besidePaper(piece[j])) { scrapOfPrint[piece[i]] = true }
        }
    }
    for i in 0..<count where isPaper[i] && scrapOfPrint[piece[i]] { isPaper[i] = false }
    // What is not paper takes the paper's level from the paper round it, ring by ring
    // outward from the paper, so it is set against its paper and not divided away.
    let own = back
    var paperCells = 0
    var known = isPaper
    var ring: [Int] = []
    for i in 0..<count where isPaper[i] { paperCells += 1 }
    func neighbours(_ i: Int) -> [Int] {
        let x = i % gw, y = i / gw
        var out: [Int] = []
        for yy in max(0, y - 1)...min(gh - 1, y + 1) { for xx in max(0, x - 1)...min(gw - 1, x + 1) where xx != x || yy != y {
            out.append(yy * gw + xx)
        } }
        return out
    }
    if paperCells > 0 {
        var queued = isPaper
        for i in 0..<count where !known[i] && neighbours(i).contains(where: { known[$0] }) { ring.append(i); queued[i] = true }
        while !ring.isEmpty {
            var values: [(Double, Double, Double)] = []
            values.reserveCapacity(ring.count)
            for i in ring {
                var sum = (0.0, 0.0, 0.0), n = 0.0
                for j in neighbours(i) where known[j] { sum.0 += back[0][j]; sum.1 += back[1][j]; sum.2 += back[2][j]; n += 1 }
                values.append((sum.0 / n, sum.1 / n, sum.2 / n))
            }
            var next: [Int] = []
            for (k, i) in ring.enumerated() { back[0][i] = values[k].0; back[1][i] = values[k].1; back[2][i] = values[k].2; known[i] = true }
            for i in ring { for j in neighbours(i) where !queued[j] { queued[j] = true; next.append(j) } }
            ring = next
        }
    }
    for c in 0..<3 { for i in 0..<count { back[c][i] = max(back[c][i], own[c][i]) } }
    back = back.map { gridRunningMean($0, gw, gh, radius: 1) }

    // The paper must be there, and light enough to be paper.
    var levels = (0..<count).map { lumOf(back, $0) }
    levels.sort()
    let sheetLevel = levels[min(count - 1, Int(Double(count) * 0.9))]
    let found = looksLikePaper * PaperLightLimits.leastPaperShareInverse >= count
        && paperCells >= PaperLightLimits.leastCells && sheetLevel >= PaperLightLimits.darkestSheet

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

/// The cells inside a printed thing: a picture, a panel, a block of colour. At each level
/// from above the lit sheet's down to the deepest shadow's, the cells darker than it fall
/// into patches. A patch whose outline is steps for `printedOutline` of its length is a
/// printed thing, with every pale part inside it. `joined` says whether the paper goes on
/// between a cell and the next by (dx, dy), either way. The edge of the picture and flat
/// fill are outline that is no step, so what runs off the page is not judged by this.
/// `piece` is each cell's piece of what was followed as paper (-1: none); `pages` are the
/// pieces as large as a page, of which only a picture's share is printed (below).
private func printedPatches(level: [Double], flat: [Bool], gw: Int, gh: Int, litLevel: Double,
                            piece: [Int], pages: [Int], size: [Int],
                            joined: (Int, Int, Int, Int) -> Bool) -> [Bool] {
    let count = gw * gh
    let four = [(-1, 0), (1, 0), (0, -1), (0, 1)]
    // Between a cell and the one to its right, and the one below.
    var goesRight = [Bool](repeating: false, count: count), goesDown = goesRight
    for y in 0..<gh { for x in 0..<gw {
        let i = y * gw + x
        if x + 1 < gw { goesRight[i] = joined(i, i + 1, 1, 0) }
        if y + 1 < gh { goesDown[i] = joined(i, i + gw, 0, 1) }
    } }
    var printed = [Bool](repeating: false, count: count)
    var seen = [Int](repeating: 0, count: count)
    var pass = 0
    // One step of the paper's own unevenness at a time.
    var cut = litLevel * (1 + PaperLightLimits.levelStep) * (1 + PaperLightLimits.levelStep)
    while cut > PaperLightLimits.deepestShadow * litLevel {
        pass += 1
        for start in 0..<count where seen[start] != pass && level[start] < cut && !flat[start] {
            var patch = [start], head = 0, steps = 0, outline = 0
            seen[start] = pass
            while head < patch.count {
                let i = patch[head]
                head += 1
                let x = i % gw, y = i / gw
                for (dx, dy) in four {
                    let xx = x + dx, yy = y + dy
                    guard xx >= 0, yy >= 0, xx < gw, yy < gh, !flat[yy * gw + xx] else { outline += 1; continue }
                    let j = yy * gw + xx
                    if level[j] < cut {
                        if seen[j] != pass { seen[j] = pass; patch.append(j) }
                    } else {
                        outline += 1
                        if !(dx != 0 ? goesRight[min(i, j)] : goesDown[min(i, j)]) { steps += 1 }
                    }
                }
            }
            guard patch.count >= PaperLightLimits.leastCells,
                  Double(steps) >= PaperLightLimits.printedOutline * Double(outline) else { continue }
            // A page's own paper in the patch stays paper when the patch holds most of the
            // page, when the patch is mostly paper, or when no steps part it from the page.
            var kept: [Int] = []
            let notPaper = patch.reduce(0) { $0 + (piece[$1] < 0 ? 1 : 0) }
            for p in pages {
                var held = 0, cutOff = 0, meeting = 0
                for i in patch where piece[i] == p {
                    held += 1
                    let x = i % gw, y = i / gw
                    for (dx, dy) in four {
                        let xx = x + dx, yy = y + dy
                        guard xx >= 0, yy >= 0, xx < gw, yy < gh else { continue }
                        let j = yy * gw + xx
                        guard piece[j] == p, level[j] >= cut else { continue }
                        meeting += 1
                        if !(dx != 0 ? goesRight[min(i, j)] : goesDown[min(i, j)]) { cutOff += 1 }
                    }
                }
                if held * 2 > size[p] || notPaper < held || cutOff * 2 < meeting { kept.append(p) }
            }
            for i in patch where !kept.contains(piece[i]) { printed[i] = true }
        }
        cut /= 1 + PaperLightLimits.levelStep
    }
    return printed
}
