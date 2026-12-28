import Foundation

// Evening out the light on a flattened page.
//
// Each panel of a folded page faces the light at its own angle, so each comes out at
// its own brightness and tint, with a jump at every crease. Within a panel the light
// changes slowly (a gradient, a soft shadow). The paper's own colour is the same
// everywhere, so the brightness of bare paper is a map of the light alone.
//
//   1. Lay a coarse grid over the picture. In each cell, for each panel apart, take a
//      high percentile of every colour channel: bare paper, not the print on it.
//   2. In each panel fit a smooth surface (up to quadratic) to those values, throwing out
//      cells that fall below it (blocks of print) or whose colour is off (coloured
//      print). What the kept cells still differ from the surface by is smoothed and put
//      back, so soft shadows are followed too.
//   3. Divide every pixel by the light at its place in its own panel, and scale so that
//      bare paper comes out at one white. The light may jump at a crease; it is blended
//      over a few millimetres there, since a crease is never placed to the pixel.
//
// Print keeps its colour and contrast against the paper: every channel of a pixel is
// scaled by the paper's level there, nothing more. Only what comes out brighter than
// paper white is squeezed, so that it does not all end at 255 (see `softWhite`).

public struct ShadingOptions {
    // MARK: Switches: an on/off for a rule (5)
    /// Paper brighter than its surroundings (a facet of a crumple turned to the light)
    /// comes out above `paperWhite`. Rather than cut everything there off at 255, which
    /// wipes out faint print lying on such a facet, the levels above `paperWhite` are
    /// squeezed into what room is left below 255: lighter stays lighter than darker.
    /// Levels up to `paperWhite` are not touched.
    public var softWhite = true
    /// Look in the picture for the jump in the paper's brightness that marks each crease,
    /// and move the crease there; and take a jump the fold model has no crease for as
    /// one more. Depth places a shallow crease only roughly, or misses it; the light
    /// shows it sharply.
    public var findCreases = true
    /// Before the smooth light is fitted, look for fold lines where the paper's light
    /// steps, and even the light across each (see SeamLight.swift). The fold model has
    /// folds along one direction only: seams are looked for across it (along either of
    /// the picture's directions when the model has no crease).
    public var evenSeams = true
    /// Once the light is modelled, check the division against the photo: where it would
    /// leave paper standing out from its surroundings more than the photo shows, it is
    /// withdrawn by the excess (see ShadingCheck.swift).
    public var checkItself = true
    /// Once each panel's light is modelled, let the paper say where along each crease one
    /// panel's light gives way to the next one's, and part the panels there rather than
    /// on the crease's straight line (see ShadingBoundary.swift).
    public var followLight = true
    public init() {}
}

/// Settled numbers beside `ShadingOptions`: no caller sets them.
enum ShadingLimits {
    // MARK: Choices: what the person asked for
    /// What bare paper is brought to, 0…255, every channel.
    static let paperWhite = 240.0
    // MARK: Weights: limits and terms of a score or an energy
    /// The level of bare paper in a cell: this fraction of its pixels are darker.
    static let percentile = 0.8
    /// The most and least a pixel may be scaled by; the three channels are held to the most together (`shadingGains`).
    static let maxGain = 3.0
    static let minGain = 0.6
    /// Half-width of the blend across a crease, meters.
    static let creaseBlend = 0.002
    /// Pixels nearer than this to a crease or to the page's edge are not measured, meters.
    static let keepOff = 0.002
    /// A cell this far below its panel's surface, as a fraction, is print, not paper.
    static let printDrop = 0.06
    /// The same for the second pass, which follows soft shadows.
    static let shadowDrop = 0.14
    /// From a cell of paper to the next the light changes by this fraction at most. A greater fall in any one channel
    /// is the edge of print, which may be coloured. Nothing printed is brighter than the paper beside it, so a rise is
    /// asked of the brightness alone: a greater one is another panel's light.
    static let smoothStep = 0.07
    /// A cell whose red or blue share differs from its panel's by more than this is
    /// coloured print.
    static let tintTolerance = 0.06
    /// Bare paper must be near white: its red and its blue may differ from its
    /// brightness by this fraction at most. Coloured paper is left as it is.
    static let paperRedTolerance = 0.15
    static let paperBlueTolerance = 0.22
    /// The page's light is evened when at least this fraction of its cells are bare white paper: a page printed all over
    /// (a poster), a cover, a coloured card or coloured paper is left as it is. The page is asked by its cells, not by
    /// its panels: a panel is or is not white paper as a whole, and one that holds 15 % of the page and lies near the
    /// limit of tint turned the evening of the whole page on and off with a millimetre of its crease. On the dev set
    /// bare white paper holds 0 to 27 % of the cells of the pages to leave, and 35 % or more of the others, large
    /// pictures and all.
    static let minPaperShare = 0.3
    /// A panel with at least this many cells of bare white paper, the number that a curved surface is fitted to, or with
    /// `minPaperShare` of its cells bare, says what its own light is.
    static let surfaceCells = 24
    /// How far from where the fold model has a crease its jump is looked for, meters.
    static let creaseReach = 0.025
    /// The least jump taken for a crease the model has (as a fraction), and for one it
    /// does not have.
    static let creaseStep = 0.02
    static let newCreaseStep = 0.03
    /// Across a crease the model does not have, the paper's tint changes little: its red and blue shares by this much
    /// at most. The edge of a band of coloured print changes it more, and there nothing else says it is a fold.
    static let creaseTint = 0.06
    /// A crease the model does not have must leave panels at least this wide, meters.
    static let minPanel = 0.025
    /// The least step taken for such a line (as a fraction, over and above the drift on
    /// either side), and the share of the page's strips it must show in.
    static let seamStep = 0.03
    static let seamShare = 0.6
    /// On a page whose depth shows no fold at all, a seam's step must be this large at
    /// least (its middle size over the strips that show it, as a fraction). A curl
    /// shades the paper smoothly, and print set in columns steps the paper's level a
    /// little at each column's edge; on three curled letters with no fold those made
    /// lines of 3.5 to 6.3 %, which were evened into bands across the print. Folds on
    /// the test sheets step 9 to 60 %.
    static let seamStepUnfolded = 0.08
    /// How far from the line the light is followed on each side, meters.
    static let seamReach = 0.05
    /// From one small cell to the next on the way out the paper's level changes by this
    /// at most (log of the ratio) more than it does in the cell before or after, and by
    /// three times this at most. A greater change is the edge of print.
    static let seamSmooth = 0.06
    /// Half-width of the mix of the two sides on the line, meters.
    static let seamBlend = 0.001
    /// The check's surroundings of a cell: the cells within this far of it, meters.
    static let checkReach = 0.03
    /// The check lets paper stand out from its surroundings by this much more than it
    /// does in the photo (log of the ratio; 0.02 is 5 levels of 240) before it acts:
    /// a cell's level is read to about a hundredth.
    static let checkMargin = 0.02
    /// The check takes a cell for paper in its surroundings' light when it differs from
    /// the bare paper round it by this at most in the photo (log of the ratio, every
    /// channel); at twice this it leaves the cell alone.
    static let checkEven = 0.03
    /// The light's boundary keeps this share of the way to the next crease clear at least.
    static let boundaryRoom = 0.4
    /// A station along a crease says where the light's boundary is when this many of its
    /// slices are witnesses for one panel or the other; and the boundary leaves the
    /// crease's line only when that many more witnesses come to lie on their own side.
    static let boundaryWitnesses = 3
    /// The boundary leaves a crease's line only when this share of the stations that fix
    /// its place lie near one slowly turning line.
    static let boundaryAgree = 0.7
    // MARK: Method: a step size, a count or a grid of the arithmetic
    /// Side of a grid cell, meters.
    static let cell = 0.008
    /// The check runs this many times: a cell's surroundings change when they are put right.
    static let checkRounds = 2
    /// The least number of measured cells the check takes for a cell's surroundings.
    static let checkLeast = 8
    /// Width of a slice across a crease in which the paper's level is read, meters.
    static let boundarySlice = 0.001
    /// The least number of pixels read in a slice for it to count.
    static let boundaryLeast = 12
}

public struct ShadingReport: Equatable {
    /// Panels the page was treated as.
    public var panels: Int
    /// Creases moved to a jump in brightness, and creases added at one.
    public var creasesMoved = 0
    public var creasesAdded = 0
    /// Fold lines the light showed, across which the light was evened first.
    public var seams = 0
    /// Mean level of bare paper in each panel before, 0…255 (green channel's weight
    /// mostly; plain luminance).
    public var paperLevels: [Double]
    /// The creases between the panels as used, in order across the page.
    public var creases: [ToneCrease] = []
    /// The least and the most each panel's paper was scaled by.
    public var gainLow: [Double] = []
    public var gainHigh: [Double] = []
    /// Share of the paper where the check withdrew the evening, and the largest change
    /// it made to the light, as a fraction (see ShadingCheck.swift).
    public var withdrawnShare = 0.0
    public var withdrawnMost = 0.0
}

/// Evens out the light on a flattened page, in place. `page` is the page's outline in
/// pixels (four corners, either winding); only pixels inside it are measured or changed.
/// `creases` are the fold lines, each as two points in pixels, in order across the page.
/// Returns nil, and leaves the picture alone, when there is too little bare paper to go by.
/// `applyBeyond`: the light is also evened this many pixels outside the outline (where
/// the paper's edge lies a little beyond it); it is still measured inside only.
/// `declined` is told why when the picture is left alone.
@discardableResult
public func evenShading(_ image: inout RGB8Image, page: [Vec2], creases: [(Vec2, Vec2)],
                        pixelsPerMeter: Double, options: ShadingOptions = ShadingOptions(),
                        applyBeyond: Double = 0, declined: ((String) -> Void)? = nil) -> ShadingReport? {
    let w = image.width, h = image.height
    guard page.count == 4, w > 8, h > 8, pixelsPerMeter > 0 else {
        declined?("the page has no four corners")
        return nil
    }

    // The page's sides as a·x + b·y + c, positive inside, in pixels.
    var area = 0.0
    for i in 0..<4 {
        let a = page[i], b = page[(i + 1) % 4]
        area += a.x * b.y - b.x * a.y
    }
    guard abs(area) > 1 else {
        declined?("the page has no area")
        return nil
    }
    let wind = area > 0 ? 1.0 : -1.0
    var sides: [(a: Double, b: Double, c: Double)] = []
    for i in 0..<4 {
        let p = page[i], q = page[(i + 1) % 4]
        let dx = q.x - p.x, dy = q.y - p.y
        let len = (dx * dx + dy * dy).squareRoot()
        guard len > 0 else {
            declined?("the page has no area")
            return nil
        }
        let a = -dy / len * wind, b = dx / len * wind
        sides.append((a, b, -(a * p.x + b * p.y)))
    }

    // The creases the same way, all facing one way, in order across the page.
    var folds: [(a: Double, b: Double, c: Double)] = []
    for (p, q) in creases {
        let dx = q.x - p.x, dy = q.y - p.y
        let len = (dx * dx + dy * dy).squareRoot()
        guard len > 0 else { continue }
        let a = -dy / len, b = dx / len
        folds.append((a, b, -(a * p.x + b * p.y)))
    }
    var moved = 0, added = 0
    /// Where a line crosses the page's middle, mm across the page from its left or top side.
    func across(_ f: (a: Double, b: Double, c: Double)) -> Double {
        let flip = abs(f.a) >= abs(f.b) ? f.a < 0 : f.b < 0
        let a = flip ? -f.a : f.a, b = flip ? -f.b : f.b, c = flip ? -f.c : f.c
        let cx = (page[0].x + page[1].x + page[2].x + page[3].x) / 4
        let cy = (page[0].y + page[1].y + page[2].y + page[3].y) / 4
        let least = page.map { a * $0.x + b * $0.y }.min() ?? 0
        return (a * cx + b * cy - least - (a * cx + b * cy + c)) / pixelsPerMeter * 1000
    }
    var used = folds.map { ToneCrease(atMM: across($0), source: "model", movedMM: 0, step: 0) }
    let untouched = options.evenSeams ? image.pixels : []
    // The fold model's own creases, and jumps along them, are its business (panels, and
    // `creasesFromLight`): seams are looked for only the other way.
    var seamWays = [true, false]
    if let f = folds.first { seamWays = [abs(f.b) < abs(f.a)] }
    let seams = options.evenSeams
        ? evenSeams(&image, sides: sides, pixelsPerMeter: pixelsPerMeter, along: seamWays,
                    least: folds.isEmpty ? ShadingLimits.seamStepUnfolded : 0).count : 0
    if options.findCreases {
        let found = creasesFromLight(image, page: page, sides: sides, folds: folds,
                                     pixelsPerMeter: pixelsPerMeter)
        used = zip(found.folds, found.seen).map { f, seen in
            var c = ToneCrease(atMM: across(f), source: "added", movedMM: 0, step: seen.step)
            if let g = seen.given, g < folds.count {
                c.movedMM = seen.step > 0 ? c.atMM - across(folds[g]) : 0
                c.source = seen.step > 0 ? "moved" : "model"
            }
            return c
        }
        folds = found.folds; moved = found.moved; added = found.added
    }
    used.sort { $0.atMM < $1.atMM }
    if folds.count > 1 {
        let n0 = (folds[0].a, folds[0].b)
        for i in folds.indices where folds[i].a * n0.0 + folds[i].b * n0.1 < 0 {
            folds[i] = (-folds[i].a, -folds[i].b, -folds[i].c)
        }
        // The first is the one the picture's middle lies farthest beyond.
        let cx = Double(w) / 2, cy = Double(h) / 2
        folds.sort { $0.a * cx + $0.b * cy + $0.c > $1.a * cx + $1.b * cy + $1.c }
    }
    let panels = folds.count + 1

    let cell = max(8.0, ShadingLimits.cell * pixelsPerMeter)
    let gw = max(1, Int((Double(w) / cell).rounded(.up))), gh = max(1, Int((Double(h) / cell).rounded(.up)))
    let cells = gw * gh
    let keepOff = ShadingLimits.keepOff * pixelsPerMeter

    var level: [[Double]] = [], weight: [[Double]] = [], field: [[Double]] = []
    var paperLevels: [Double] = []
    // Where the light's boundary leaves each crease's line; nowhere, to begin with.
    var shifts = CreaseShifts()
    shifts.bent = [Bool](repeating: false, count: folds.count)
    shifts.most = [Double](repeating: 0, count: folds.count)
    /// Steps 1 and 2 of this file's head, with the panels parted as `shifts` has them.
    /// Returns why the light cannot be modelled, or nil when it is.
    func modelLight() -> String? {
        // MARK: 1. bare paper in every cell of every panel
        let bins = 128
        var hist = [UInt16](repeating: 0, count: panels * cells * 3 * bins)
        var count = [Int32](repeating: 0, count: panels * cells)
        let step = w * h > 600_000 ? 2 : 1
        image.pixels.withUnsafeBufferPointer { px in
            var y = 0
            while y < h {
                let fy = Double(y)
                let gy = min(gh - 1, Int(fy / cell))
                var x = 0
                while x < w {
                    defer { x += step }
                    let fx = Double(x)
                    var inside = true
                    for s in sides where s.a * fx + s.b * fy + s.c < keepOff { inside = false; break }
                    guard inside else { continue }
                    var panel = 0
                    var near = false
                    for (j, f) in folds.enumerated() {
                        var d = f.a * fx + f.b * fy + f.c
                        if shifts.bent[j] { d -= shifts.at(j, f.a, f.b, fx, fy) }
                        if abs(d) < keepOff { near = true; break }
                        if d > 0 { panel += 1 }
                    }
                    guard !near else { continue }
                    let ci = panel * cells + gy * gw + min(gw - 1, Int(fx / cell))
                    let i = (y * w + x) * 3
                    let base = ci * 3 * bins
                    for ch in 0..<3 {
                        let k = base + ch * bins + Int(px[i + ch]) >> 1
                        if hist[k] < UInt16.max { hist[k] += 1 }
                    }
                    count[ci] += 1
                }
                y += step
            }
        }
        let full = (cell / Double(step)) * (cell / Double(step))
        let minCount = Int32(max(12, full * 0.15))
        // level[panel][channel][cell]; weight[panel][cell]
        level = [[Double]](repeating: [Double](repeating: 0, count: cells * 3), count: panels)
        weight = [[Double]](repeating: [Double](repeating: 0, count: cells), count: panels)
        for p in 0..<panels {
            for c in 0..<cells {
                let n = count[p * cells + c]
                guard n >= minCount else { continue }
                let want = Int((Double(n) * ShadingLimits.percentile).rounded(.down))
                for ch in 0..<3 {
                    let b = paperBin(hist, base: (p * cells + c) * 3 * bins + ch * bins, bins: bins, want: want)
                    level[p][c * 3 + ch] = Double(b) * 2 + 1
                }
                weight[p][c] = min(1, Double(n) / full)
            }
        }

        // MARK: 2. the light in every panel
        func lum(_ p: Int, _ c: Int) -> Double {
            luma(level[p][c * 3], level[p][c * 3 + 1], level[p][c * 3 + 2])
        }
        field = [[Double]](repeating: [Double](repeating: 0, count: cells * 3), count: panels)
        paperLevels = [Double](repeating: 0, count: panels)
        var usable = [Bool](repeating: false, count: panels)
        var cellsWithData = 0, notPaper = 0, barePaper = 0
        for p in 0..<panels {
            let have = (0..<cells).filter { weight[p][$0] > 0 }
            guard have.count >= 3 else { continue }
            // The panel's own tint: the middle red and blue share of its cells.
            let rs = have.map { level[p][$0 * 3] / max(1, lum(p, $0)) }.sorted()
            let bs = have.map { level[p][$0 * 3 + 2] / max(1, lum(p, $0)) }.sorted()
            let rMid = rs[rs.count / 2], bMid = bs[bs.count / 2]
            var keep = have.filter {
                let l = max(1, lum(p, $0))
                return PaperModel.shadingCellOfPanelTint(red: level[p][$0 * 3], blue: level[p][$0 * 3 + 2], light: l,
                                                         rMid: rMid, bMid: bMid, tolerance: ShadingLimits.tintTolerance)
            }
            guard keep.count >= 3 else { continue }
            let neutral = keep
            cellsWithData += have.count
            if abs(rMid - 1) > ShadingLimits.paperRedTolerance || abs(bMid - 1) > ShadingLimits.paperBlueTolerance {
                notPaper += have.count
                continue
            }
            // A surface through the brightness, refitted without the cells that fall below it.
            var coef = [Double](repeating: 0, count: 6)
            func terms(_ c: Int, _ order: Int) -> [Double] {
                let x = (Double(c % gw) + 0.5) / Double(gw) * 2 - 1, y = (Double(c / gw) + 0.5) / Double(gh) * 2 - 1
                switch order {
                case 0: return [1]
                case 1: return [1, x, y]
                default: return [1, x, y, x * x, x * y, y * y]
                }
            }
            func value(_ k: [Double], _ c: Int) -> Double {
                let t = terms(c, k.count == 1 ? 0 : (k.count == 3 ? 1 : 2))
                var v = 0.0
                for i in t.indices { v += k[i] * t[i] }
                return v
            }
            func fit(_ ids: [Int], _ get: (Int) -> Double) -> [Double] {
                let order = ids.count >= ShadingLimits.surfaceCells ? 2 : (ids.count >= 8 ? 1 : 0)
                return leastSquares(ids.map { terms($0, order) }, ids.map(get), ids.map { weight[p][$0] })
                    ?? [ids.map(get).reduce(0, +) / Double(ids.count)]
            }
            coef = fit(keep) { lum(p, $0) }
            for _ in 0..<5 {
                let next = neutral.filter {
                    let f = value(coef, $0), v = lum(p, $0)
                    return v >= f * (1 - ShadingLimits.printDrop) && v <= f * 1.12
                }
                guard next.count >= 3 else { break }
                if next == keep { break }
                keep = next
                coef = fit(keep) { lum(p, $0) }
            }
            barePaper += keep.count
            if keep.count < ShadingLimits.surfaceCells, Double(keep.count) < ShadingLimits.minPaperShare * Double(have.count) {
                notPaper += have.count
                continue
            }
            // Every channel through the kept cells; then what is left over, smoothed.
            var follow = neutral.filter {
                let f = value(coef, $0), v = lum(p, $0)
                return v >= f * (1 - ShadingLimits.shadowDrop) && v <= f * 1.15
            }
            // Light may also change its tint and fall off steeply, as in the valley of a
            // fold. It does so smoothly, where print has an edge: take in, step by step, the
            // cells that differ only a little from a neighbour already taken.
            var taken = [Bool](repeating: false, count: cells)
            for c in follow { taken[c] = true }
            var grew = true, rounds = 0
            while grew, rounds < 40 {
                grew = false; rounds += 1
                for c in have where !taken[c] {
                    let x = c % gw, y = c / gw
                    for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] {
                        guard nx >= 0, nx < gw, ny >= 0, ny < gh, taken[ny * gw + nx] else { continue }
                        let n = ny * gw + nx
                        var close = lum(p, c) <= max(1, lum(p, n)) * (1 + ShadingLimits.smoothStep)
                        for ch in 0..<3 where level[p][c * 3 + ch] < level[p][n * 3 + ch] * (1 - ShadingLimits.smoothStep) {
                            close = false
                        }
                        if close { taken[c] = true; follow.append(c); grew = true; break }
                    }
                }
            }
            var mean = 0.0
            for ch in 0..<3 {
                let k = fit(keep) { level[p][$0 * 3 + ch] }
                var ratio = [Double](repeating: 0, count: cells), rw = [Double](repeating: 0, count: cells)
                for c in follow {
                    let f = max(1, value(k, c))
                    ratio[c] = level[p][c * 3 + ch] / f * weight[p][c]
                    rw[c] = weight[p][c]
                }
                blur(&ratio, gw, gh); blur(&rw, gw, gh)
                // The surface says nothing beyond the paper it was fitted to, and carried on across a shade it was not it
                // runs off, each channel its own way, into a band of false colour: the light is taken no darker and no
                // brighter than paper is seen in it.
                let seen = follow.map { level[p][$0 * 3 + ch] }
                let chLo = seen.min() ?? 0, chHi = seen.max() ?? 255
                for c in 0..<cells {
                    // Where no paper is near, trust the surface alone.
                    let q = rw[c] > 0.05 ? ratio[c] / rw[c] : 1
                    let trust = min(1, rw[c] / 0.3)
                    let v = value(k, c) * (1 + (q - 1) * trust)
                    field[p][c * 3 + ch] = min(max(v, chLo), chHi)
                }
                if ch == 1 { mean = keep.map { level[p][$0 * 3 + 1] }.reduce(0, +) / Double(keep.count) }
            }
            paperLevels[p] = mean
            usable[p] = true
        }
        // Enough bare white paper on the page, or nothing is done.
        guard usable.contains(true), Double(barePaper) >= ShadingLimits.minPaperShare * Double(cellsWithData) else {
            return cellsWithData == 0 ? "too little of the page could be measured"
                : (notPaper > 0 || usable.contains(true) ? "too little of the page is bare white paper" : "too little bare paper to go by")
        }
        // A panel with no paper to go by borrows another's light, as it is where that one's paper ends: of the nearest
        // panels to either side the one whose light its own cells are more like.
        for p in 0..<panels where !usable[p] {
            var best: Int?, least = Double.infinity
            let have = (0..<cells).filter { weight[p][$0] > 0 }
            for q in [(0..<p).last { usable[$0] }, ((p + 1)..<max(p + 1, panels)).first { usable[$0] }].compactMap({ $0 }) {
                let lent = lightCarriedOn(field[q], from: weight[q], gw: gw, gh: gh)
                let off = have.map { c in (0..<3).map { abs(Maths.log(max(1, level[p][c * 3 + $0]) / max(1, lent[c * 3 + $0]))) }.max()! }.sorted()
                let middle = off.isEmpty ? 0 : off[off.count / 2]
                if best == nil || middle < least { best = q; least = middle }
            }
            if let q = best {
                field[p] = lightCarriedOn(field[q], from: weight[q], gw: gw, gh: gh)
                paperLevels[p] = paperLevels[q]
            }
        }

        return nil
    }
    func leaveAlone(_ why: String) {
        if seams > 0 { image.pixels = untouched }
        declined?(why)
    }
    if let why = modelLight() {
        leaveAlone(why)
        return nil
    }
    // MARK: 2a. the panels parted where the light steps (ShadingBoundary.swift)
    if options.followLight, !folds.isEmpty {
        let found = creaseShiftsFromLight(image, page: page, sides: sides, folds: folds, field: field, gw: gw, gh: gh,
                                          cell: cell, pixelsPerMeter: pixelsPerMeter)
        if found.bent.contains(true) {
            // The light again, each panel now measured on its own paper.
            let straight = (level, weight, field, paperLevels)
            shifts = found
            if modelLight() != nil {
                shifts.bent = [Bool](repeating: false, count: folds.count)
                shifts.most = [Double](repeating: 0, count: folds.count)
                (level, weight, field, paperLevels) = straight
            }
        }
    }

    // MARK: 2b. the check on itself (ShadingCheck.swift)
    let white = ShadingLimits.paperWhite
    var check = LightCheck()
    if options.checkItself {
        let reach = max(1, Int((ShadingLimits.checkReach * pixelsPerMeter / cell).rounded()))
        check = withdrawWhereLessEven(field: &field, level: level, weight: weight, gw: gw, gh: gh,
                                      reach: reach, white: white)
    }
    var gainLow = [Double](repeating: 1, count: panels), gainHigh = gainLow
    for p in 0..<panels {
        var lo = Double.infinity, hi = 0.0
        for c in 0..<cells where weight[p][c] > 0 {
            let each = shadingGains(field[p][c * 3], field[p][c * 3 + 1], field[p][c * 3 + 2], white: white)
            let g = luma(each.0, each.1, each.2)
            lo = min(lo, g); hi = max(hi, g)
        }
        if hi > 0 { gainLow[p] = (lo * 100).rounded() / 100; gainHigh[p] = (hi * 100).rounded() / 100 }
    }

    // MARK: 3. divide
    let blend = max(1.0, ShadingLimits.creaseBlend * pixelsPerMeter)
    // Room above paper white for what is brighter than paper; none when it is not wanted.
    let room = options.softWhite ? 254.5 - white : 0
    let flat = field.flatMap { $0 }
    let foldCount = folds.count
    let foldLines = folds, sideLines = sides
    let parted = shifts, bent = shifts.bent
    flat.withUnsafeBufferPointer { fld in
        image.pixels.withUnsafeMutableBufferPointer { px in
            @inline(__always) func light(_ p: Int, _ c00: Int, _ c10: Int, _ c01: Int, _ c11: Int,
                                         _ ax: Double, _ ay: Double, _ ch: Int) -> Double {
                let o = p * cells * 3 + ch
                let top = fld[o + c00 * 3] * (1 - ax) + fld[o + c10 * 3] * ax
                let bot = fld[o + c01 * 3] * (1 - ax) + fld[o + c11 * 3] * ax
                return top * (1 - ay) + bot * ay
            }
            // Every pixel is divided alone, in place: the rows run in bands at once.
            concurrentBands(h) { rows in
                for y in rows {
                    let fy = Double(y)
                    let gyf = min(max(fy / cell - 0.5, 0), Double(gh - 1))
                    let gy0 = min(gh - 1, Int(gyf)), gy1 = min(gh - 1, gy0 + 1)
                    let ay = gyf - Double(gy0)
                    for x in 0..<w {
                        let fx = Double(x)
                        var inside = true
                        for s in sideLines where s.a * fx + s.b * fy + s.c < -0.5 - applyBeyond { inside = false; break }
                        guard inside else { continue }
                        var panel = 0
                        var nearDist = Double.infinity
                        var nearFold = -1
                        for j in 0..<foldCount {
                            let f = foldLines[j]
                            var d = f.a * fx + f.b * fy + f.c
                            if bent[j] { d -= parted.at(j, f.a, f.b, fx, fy) }
                            if d > 0 { panel += 1 }
                            if abs(d) < abs(nearDist) { nearDist = d; nearFold = j }
                        }
                        let gxf = min(max(fx / cell - 0.5, 0), Double(gw - 1))
                        let gx0 = min(gw - 1, Int(gxf)), gx1 = min(gw - 1, gx0 + 1)
                        let ax = gxf - Double(gx0)
                        let c00 = gy0 * gw + gx0, c10 = gy0 * gw + gx1, c01 = gy1 * gw + gx0, c11 = gy1 * gw + gx1
                        let i = (y * w + x) * 3
                        // Across a crease: from the panel before it to the panel after it.
                        var mix = -1.0
                        if nearFold >= 0, abs(nearDist) < blend {
                            let u = (nearDist + blend) / (2 * blend)
                            mix = u * u * (3 - 2 * u)
                        }
                        @inline(__always) func here(_ ch: Int) -> Double {
                            mix >= 0 ? light(nearFold, c00, c10, c01, c11, ax, ay, ch) * (1 - mix)
                                    + light(nearFold + 1, c00, c10, c01, c11, ax, ay, ch) * mix
                                : light(panel, c00, c10, c01, c11, ax, ay, ch)
                        }
                        let gains = shadingGains(here(0), here(1), here(2), white: white)
                        for ch in 0..<3 {
                            var v = Double(px[i + ch]) * (ch == 0 ? gains.0 : (ch == 1 ? gains.1 : gains.2))
                            if v > white, room > 0 { v = white + room * (1 - Maths.exp((white - v) / room)) }
                            px[i + ch] = v >= 255 ? 255 : UInt8(v + 0.5)
                        }
                    }
                }
            }
        }
    }
    var report = ShadingReport(panels: panels, creasesMoved: moved, creasesAdded: added, seams: seams,
                               paperLevels: paperLevels.map { ($0 * 10).rounded() / 10 })
    if let f = folds.first, used.count == folds.count {
        let backward = abs(f.a) >= abs(f.b) ? f.a < 0 : f.b < 0
        for i in used.indices {
            used[i].bentMM = shifts.most[backward ? folds.count - 1 - i : i] / pixelsPerMeter * 1000
        }
    }
    report.creases = used.map {
        ToneCrease(atMM: ($0.atMM * 10).rounded() / 10, source: $0.source,
                   movedMM: ($0.movedMM * 10).rounded() / 10, step: ($0.step * 1000).rounded() / 1000,
                   bentMM: ($0.bentMM * 10).rounded() / 10)
    }
    report.gainLow = gainLow
    report.gainHigh = gainHigh
    // Panels are numbered along the creases' normal; the report runs left to right (or
    // top to bottom), as its creases do.
    if let f = folds.first, abs(f.a) >= abs(f.b) ? f.a < 0 : f.b < 0 {
        report.paperLevels.reverse(); report.gainLow.reverse(); report.gainHigh.reverse()
    }
    report.withdrawnShare = (check.share * 1000).rounded() / 1000
    report.withdrawnMost = (check.most * 1000).rounded() / 1000
    return report
}

/// What the three channels of a pixel are scaled by in light `r`, `g`, `b`. Where a channel asks for more than `maxGain`,
/// all three are held back alike: the paper comes out darker than white there but in no false colour. (Each held
/// back by itself, the blue of a warm shade fell short alone, and the shade by a book's spine came out yellow.)
@inline(__always)
func shadingGains(_ r: Double, _ g: Double, _ b: Double, white: Double) -> (Double, Double, Double) {
    let want = (white / max(1, r), white / max(1, g), white / max(1, b))
    let held = min(1, ShadingLimits.maxGain / max(want.0, want.1, want.2))
    return (max(ShadingLimits.minGain, want.0 * held), max(ShadingLimits.minGain, want.1 * held), max(ShadingLimits.minGain, want.2 * held))
}

/// A panel's light past its own paper: at each cell what it is at the nearest cell where that panel has paper. The
/// surface fitted to a panel says nothing beyond it, and carried on across another one it runs off, each channel its
/// own way, into bands of false colour.
func lightCarriedOn(_ field: [Double], from weight: [Double], gw: Int, gh: Int) -> [Double] {
    let own = (0..<(gw * gh)).filter { weight[$0] > 0 }
    guard !own.isEmpty else { return field }
    var out = field
    for c in 0..<(gw * gh) where weight[c] <= 0 {
        let x = c % gw, y = c / gw
        var best = own[0], least = Int.max
        for n in own {
            let dx = n % gw - x, dy = n / gw - y, d = dx * dx + dy * dy
            if d < least { least = d; best = n }
        }
        for ch in 0..<3 { out[c * 3 + ch] = field[best * 3 + ch] }
    }
    return out
}

/// Where the paper's brightness jumps along a line right across the page: the creases,
/// as the light shows them. Each crease of `folds` is moved to its own jump, if
/// there is one (`within` meters of it; `jumpsOfCreases`); a jump with no crease near it is added as one, if it runs the whole way
/// across, leaves wide panels and makes no more than three creases (four panels).
/// With no creases given, both of the page's directions are tried.
/// `seen` says of each crease returned what the light showed: the crease of `folds` it
/// stands for (nil for one added), the size of the jump (0 when none was found and the
/// crease is as given), and whether the jump ran right across the page.
func creasesFromLight(_ image: RGB8Image, page: [Vec2], sides: [(a: Double, b: Double, c: Double)],
                      folds: [(a: Double, b: Double, c: Double)], pixelsPerMeter: Double,
                      within: Double = ShadingLimits.creaseReach, note: ((String) -> Void)? = nil)
    -> (folds: [(a: Double, b: Double, c: Double)], moved: Int, added: Int, seen: [LightSeen]) {
    let w = image.width, h = image.height
    let keepOff = ShadingLimits.keepOff * pixelsPerMeter
    let bin = max(3.0, 0.0015 * pixelsPerMeter)
    let strips = 8, levels = 64, gap = 1, span = 4

    struct Jump { var at: Double; var slope: Double; var size: Double; var allAcross: Bool; var tint = 0.0 }
    /// Jumps across the direction (nx, ny), as offsets n·p, strongest first.
    func jumps(_ nx: Double, _ ny: Double) -> (list: [Jump], lo: Double, hi: Double) {
        let ux = -ny, uy = nx
        let ds = page.map { nx * $0.x + ny * $0.y }, us = page.map { ux * $0.x + uy * $0.y }
        let dLo = ds.min()!, dHi = ds.max()!, uLo = us.min()!, uHi = us.max()!
        let nb = Int((dHi - dLo) / bin) + 1
        guard nb > 4 * (gap + span), uHi > uLo else { return ([], dLo, dHi) }
        var hist = [UInt16](repeating: 0, count: strips * nb * 3 * levels)
        var count = [Int32](repeating: 0, count: strips * nb)
        let step = w * h > 600_000 ? 2 : 1
        image.pixels.withUnsafeBufferPointer { px in
            var y = 0
            while y < h {
                let fy = Double(y)
                var x = 0
                while x < w {
                    defer { x += step }
                    let fx = Double(x)
                    var inside = true
                    for s in sides where s.a * fx + s.b * fy + s.c < keepOff { inside = false; break }
                    guard inside else { continue }
                    let b = min(nb - 1, max(0, Int((nx * fx + ny * fy - dLo) / bin)))
                    let k = min(strips - 1, max(0, Int((ux * fx + uy * fy - uLo) / (uHi - uLo) * Double(strips))))
                    let i = (y * w + x) * 3
                    let base = (k * nb + b) * 3 * levels
                    for ch in 0..<3 {
                        let j = base + ch * levels + Int(px[i + ch]) >> 2
                        if hist[j] < UInt16.max { hist[j] += 1 }
                    }
                    count[k * nb + b] += 1
                }
                y += step
            }
        }
        // Paper's level in every strip and bin: [strip][bin] of (r, g, b), nil where bare.
        var paper = [[(Double, Double, Double)?]](repeating: [(Double, Double, Double)?](repeating: nil, count: nb), count: strips)
        for k in 0..<strips {
            for b in 0..<nb {
                let n = Int(count[k * nb + b])
                guard n >= 12 else { continue }
                let want = Int(Double(n) * ShadingLimits.percentile)
                var v = [0.0, 0.0, 0.0]
                for ch in 0..<3 {
                    let l = paperBin(hist, base: (k * nb + b) * 3 * levels + ch * levels, bins: levels, want: want)
                    v[ch] = Double(l) * 4 + 2
                }
                paper[k][b] = (v[0], v[1], v[2])
            }
        }
        func median(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
        /// The paper on one side of a boundary in a strip: middle level of `span` bins.
        func side(_ k: Int, _ from: Int) -> (l: Double, r: Double, b: Double)? {
            var ls: [Double] = [], rs: [Double] = [], bs: [Double] = []
            for b in from..<from + span {
                guard b >= 0, b < nb, let p = paper[k][b] else { continue }
                let l = luma(p.0, p.1, p.2)
                ls.append(l); rs.append(p.0 / max(1, l)); bs.append(p.2 / max(1, l))
            }
            guard ls.count >= span - 1 else { return nil }
            return (median(ls), median(rs), median(bs))
        }
        // step[k][b]: log of the jump in strip k across the boundary before bin b.
        var stepOf = [[Double?]](repeating: [Double?](repeating: nil, count: nb), count: strips)
        var tintOf = [[Double]](repeating: [Double](repeating: 0, count: nb), count: strips)
        for k in 0..<strips {
            for b in (gap + span)..<(nb - gap - span) {
                guard let l = side(k, b - gap - span), let r = side(k, b + gap) else { continue }
                stepOf[k][b] = Maths.log(max(1, r.l) / max(1, l.l))
                tintOf[k][b] = max(abs(r.r - l.r), abs(r.b - l.b))
            }
        }
        var whole = [Double](repeating: 0, count: nb)
        var allAcross = [Bool](repeating: false, count: nb)
        var tintAt = [Double](repeating: 0, count: nb)
        for b in 0..<nb {
            let v = (0..<strips).compactMap { stepOf[$0][b] }
            guard v.count >= 5 else { continue }
            let m = median(v)
            let agree = v.filter { $0 * m > 0 && abs($0) >= 0.5 * abs(m) }.count
            let tint = median((0..<strips).filter { stepOf[$0][b] != nil }.map { tintOf[$0][b] })
            // A jump in brightness right across the page; its change of tint is judged where the jump is used.
            if Double(agree) >= 0.7 * Double(v.count) {
                whole[b] = m
                tintAt[b] = tint
                allAcross[b] = v.count >= strips - 1 && agree >= v.count - 1
            }
        }
        var list: [Jump] = []
        for b in 0..<nb where abs(whole[b]) >= ShadingLimits.creaseStep {
            // The largest for four bins to either side; of a run of bins all alike the middle one: one step is one jump.
            var from = b, to = b
            while from > 0, abs(whole[from - 1]) == abs(whole[b]) { from -= 1 }
            while to < nb - 1, abs(whole[to + 1]) == abs(whole[b]) { to += 1 }
            guard b == (from + to) / 2, !(max(0, b - 4)...min(nb - 1, b + 4)).contains(where: { abs(whole[$0]) > abs(whole[b]) }) else { continue }
            // Each strip's own place for it, and a line through them.
            var pts: [(u: Double, d: Double)] = []
            for k in 0..<strips {
                var best: Int?
                for o in max(0, b - 3)...min(nb - 1, b + 3) {
                    guard let v = stepOf[k][o], v * whole[b] > 0, abs(v) >= 0.02 else { continue }
                    let most = best.map { abs(stepOf[k][$0]!) } ?? 0
                    if abs(v) > most || (abs(v) == most && abs(o - b) < abs(best! - b)) { best = o }
                }
                if let o = best {
                    pts.append((uLo + (Double(k) + 0.5) / Double(strips) * (uHi - uLo), dLo + Double(o) * bin))
                }
            }
            var at = dLo + Double(b) * bin, slope = 0.0
            if pts.count >= 5 {
                let um = pts.map { $0.u }.reduce(0, +) / Double(pts.count)
                let dm = pts.map { $0.d }.reduce(0, +) / Double(pts.count)
                var suu = 0.0, sud = 0.0
                for p in pts { suu += (p.u - um) * (p.u - um); sud += (p.u - um) * (p.d - dm) }
                if suu > 0 {
                    slope = max(-0.04, min(0.04, sud / suu))
                    at = dm - slope * um
                }
            }
            list.append(Jump(at: at, slope: pts.count >= 5 ? slope : 0, size: abs(whole[b]), allAcross: allAcross[b], tint: tintAt[b]))
        }
        // `at` is the offset at u = 0 when there is a slope.
        return (list.sorted { $0.size > $1.size }, dLo, dHi)
    }
    func line(_ nx: Double, _ ny: Double, _ j: Jump) -> (a: Double, b: Double, c: Double) {
        // n·p − slope·(u·p) − at = 0
        let a = nx + j.slope * ny, b = ny - j.slope * nx
        let len = (a * a + b * b).squareRoot()
        return (a / len, b / len, -j.at / len)
    }
    let cx = page.map { $0.x }.reduce(0, +) / 4, cy = page.map { $0.y }.reduce(0, +) / 4
    let reach = within * pixelsPerMeter, minPanel = ShadingLimits.minPanel * pixelsPerMeter

    func settle(_ nx: Double, _ ny: Double, _ given: [(a: Double, b: Double, c: Double)])
        -> (folds: [(a: Double, b: Double, c: Double)], moved: Int, added: Int, weight: Double, seen: [LightSeen]) {
        let found = jumps(nx, ny)
        let ux = -ny, uy = nx
        let uMid = ux * cx + uy * cy
        func offset(_ j: Jump) -> Double { j.at + j.slope * uMid }   // at the page's middle
        if let note = note {
            let mm = 1000 / pixelsPerMeter
            note(String(format: "jumps across (%.2f, %.2f), page %.0f mm: ", nx, ny, (found.hi - found.lo) * mm)
                + found.list.sorted { offset($0) < offset($1) }.map {
                    String(format: "%.0f mm %.0f%%%@", (offset($0) - found.lo) * mm, $0.size * 100, $0.allAcross ? " across" : "")
                }.joined(separator: ", "))
        }
        var out: [(a: Double, b: Double, c: Double)] = []
        var seen: [LightSeen] = []
        var places: [Double] = []
        var used = Set<Int>()
        var moved = 0, weight = 0.0
        // Where each given crease crosses the page's middle, as an offset along n.
        let here = given.map { f -> Double in
            nx * cx + ny * cy - (f.a * cx + f.b * cy + f.c) * (f.a * nx + f.b * ny)
        }
        // At a fold the sheet is known to have, the light on the two panels may be of two colours (a window and a
        // lamp): the change of tint says nothing against the jump.
        let claimed = jumpsOfCreases(at: here, jumps: found.list.map { (offset($0), $0.size) }, reach: reach)
        for (gi, f) in given.enumerated() {
            if let i = claimed[gi] {
                used.insert(i); moved += 1; weight += found.list[i].size
                out.append(line(nx, ny, found.list[i])); places.append(offset(found.list[i]))
                seen.append(LightSeen(given: gi, step: found.list[i].size, allAcross: found.list[i].allAcross))
            } else {
                out.append(f); places.append(here[gi])
                seen.append(LightSeen(given: gi, step: 0, allAcross: false))
            }
        }
        var added = 0
        for (i, j) in found.list.enumerated() where !used.contains(i) && j.allAcross && j.size >= ShadingLimits.newCreaseStep && j.tint <= ShadingLimits.creaseTint {
            let o = offset(j)
            guard o - found.lo >= minPanel, found.hi - o >= minPanel,
                  places.allSatisfy({ abs($0 - o) >= minPanel }), out.count < max(3, given.count) else { continue }
            out.append(line(nx, ny, j)); places.append(o); added += 1; weight += j.size
            seen.append(LightSeen(given: nil, step: j.size, allAcross: true))
        }
        return (out, moved, added, weight, seen)
    }

    if let f = folds.first {
        let r = settle(f.a, f.b, folds)
        return (r.folds, r.moved, r.added, r.seen)
    }
    // No crease known: try across each pair of the page's sides.
    var best: (folds: [(a: Double, b: Double, c: Double)], moved: Int, added: Int, weight: Double, seen: [LightSeen])?
    for i in 0..<2 {
        let p = page[i], q = page[i + 1]
        let dx = q.x - p.x, dy = q.y - p.y
        let len = (dx * dx + dy * dy).squareRoot()
        guard len > 0 else { continue }
        let r = settle(dx / len, dy / len, [])
        if r.added > 0, best == nil || r.weight > best!.weight { best = r }
    }
    return (best?.folds ?? [], 0, best?.added ?? 0, best?.seen ?? [])
}

/// Which jump in the light each crease stands for: an index into `jumps`, or nil. The creases are taken together, for each
/// jump is one crease's and they lie in the same order across the page: of all such ways the one with the most light in
/// it; of two ways alike, the one that moves the creases less. (Asked
/// one after another, each for the largest jump in its reach, a book's outer fold took the step of the gutter from the
/// gutter's own when it lay within 25 mm of it, and not when it lay 26 mm off.)
func jumpsOfCreases(at creases: [Double], jumps: [(at: Double, size: Double)], reach: Double) -> [Int?] {
    let cs = creases.indices.sorted { creases[$0] < creases[$1] }, js = jumps.indices.sorted { jumps[$0].at < jumps[$1].at }
    var out = [Int?](repeating: nil, count: creases.count)
    guard !cs.isEmpty, !js.isEmpty, reach > 0 else { return out }
    // best[i][k]: the most that the first i creases make of the first k jumps.
    var best = [[Double]](repeating: [Double](repeating: 0, count: js.count + 1), count: cs.count + 1)
    func worth(_ i: Int, _ k: Int) -> Double {
        let off = (jumps[js[k]].at - creases[cs[i]]) / reach
        return abs(off) <= 1 ? jumps[js[k]].size - 1e-6 * abs(off) : 0
    }
    for i in cs.indices {
        for k in js.indices {
            best[i + 1][k + 1] = max(best[i][k + 1], best[i + 1][k], best[i][k] + max(0, worth(i, k)))
        }
    }
    var i = cs.count, k = js.count
    while i > 0, k > 0 {
        if best[i][k] == best[i][k - 1] { k -= 1 }
        else if best[i][k] == best[i - 1][k] { i -= 1 }
        else { out[cs[i - 1]] = js[k - 1]; i -= 1; k -= 1 }
    }
    return out
}

/// What the light showed of one crease (see `creasesFromLight`).
struct LightSeen: Equatable {
    var given: Int?
    var step: Double
    var allAcross: Bool
}

/// Weighted least squares by the normal equations. Nil when they cannot be solved.
private func leastSquares(_ rows: [[Double]], _ values: [Double], _ weights: [Double]) -> [Double]? {
    guard let n = rows.first?.count, rows.count >= n else { return nil }
    var a = [[Double]](repeating: [Double](repeating: 0, count: n + 1), count: n)
    for (r, row) in rows.enumerated() {
        let wt = weights[r]
        for i in 0..<n {
            for j in 0..<n { a[i][j] += wt * row[i] * row[j] }
            a[i][n] += wt * row[i] * values[r]
        }
    }
    for i in 0..<n { a[i][i] += 1e-9 }
    for col in 0..<n {
        var pivot = col
        for r in col + 1..<n where abs(a[r][col]) > abs(a[pivot][col]) { pivot = r }
        guard abs(a[pivot][col]) > 1e-12 else { return nil }
        a.swapAt(col, pivot)
        for r in 0..<n where r != col {
            let f = a[r][col] / a[col][col]
            if f == 0 { continue }
            for c in col...n { a[r][c] -= f * a[col][c] }
        }
    }
    return (0..<n).map { a[$0][n] / a[$0][$0] }
}

/// A small smoothing of a grid, in place: 1-2-1 along rows and columns, twice.
private func blur(_ v: inout [Double], _ gw: Int, _ gh: Int) {
    var t = v
    for _ in 0..<2 {
        for y in 0..<gh {
            for x in 0..<gw {
                let l = v[y * gw + max(0, x - 1)], r = v[y * gw + min(gw - 1, x + 1)]
                t[y * gw + x] = 0.25 * l + 0.5 * v[y * gw + x] + 0.25 * r
            }
        }
        for y in 0..<gh {
            for x in 0..<gw {
                let u = t[max(0, y - 1) * gw + x], d = t[min(gh - 1, y + 1) * gw + x]
                v[y * gw + x] = 0.25 * u + 0.5 * t[y * gw + x] + 0.25 * d
            }
        }
    }
}
