import Foundation

// Limits named by cleanup row 16 (docs/STAGES.md). Each value is the literal that stood in the code, in the
// type the code gave it, and the code was not changed otherwise. The comment after a constant gives its unit or
// share where that is known; where there is none, unit, bin and source were not recorded. Grouped by the
// function that uses them; the header names the first.
// evenShading
private let countLimit1: Int = 4
private let wLimit2: Int = 8
private let hLimit3: Int = 8
private let evenShadingLimit4: Int = 4
private let evenShadingLimit5: Int = 4
private let evenShadingValue6: Double = 8.0
private let hLimit7: Int = 600_000
private let evenShadingLimit8: Int = 3
private let evenShadingValue9: Double = 12
private let fullFactor10: Double = 0.15
private let evenShadingLimit11: Int = 3
private let countLimit15: Int = 3
private let countLimit16: Int = 3
private let countValue14: Int = 6
// value
private let countLimit17: Int = 3
// fit
private let countLimit18: Int = 24
private let countLimit19: Int = 8
// evenShading
private let evenShadingLimit18: Int = 5
private let fFactor19: Double = 1.12
private let countLimit20: Int = 3
private let fFactor21: Double = 1.15
private let roundsLimit22: Int = 40
private let evenShadingLimit23: Int = 3
private let evenShadingValue24: Double = 255
private let evenShadingLimit25: Int = 3
private let evenShadingFactor26: Double = 1.15
private let cLimit27: Double = 0.05
private let cFactor28: Double = 0.3
private let evenShadingValue29: Double = 30
private let evenShadingValue30: Double = 60
private let notPaperLimit31: Double = 0.15
private let whiteOffset32: Double = 254.5
private let evenShadingValue33: Double = 3
private let evenShadingLimit34: Int = 3
private let vLimit35: Double = 255
private let evenShadingFactor36: Double = 10
private let evenShadingFactor37: Double = 10
// creasesFromLight
private let creasesFromLightValue38: Double = 3.0
private let pixelsPerMeterFactor39: Double = 0.0015
// jumps
private let nbLimit40: Int = 4
private let hLimit41: Int = 600_000
private let jumpsLimit42: Int = 3
private let nLimit43: Int = 12
private let jumpsLimit44: Int = 3
private let lFactor45: Double = 4
private let countLimit47: Int = 5
private let agreeLimit47: Double = 0.7
private let vLimit48: Double = 0.02
private let countLimit49: Int = 5
private let jumpsValue50: Double = 0.04
private let countLimit51: Int = 5
// creasesFromLight
private let creasesFromLightFactor52: Double = 4
private let creasesFromLightFactor53: Double = 4
// settle
private let pixelsPerMeterFactor54: Double = 1000
// leastSquares
private let leastSquaresValue55: Double = 1e-9
private let colLimit56: Double = 1e-12
// blur
private let lFactor57: Double = 0.25
private let xOffset58: Double = 0.25
private let uFactor59: Double = 0.25
private let xOffset60: Double = 0.25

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
    // MARK: Choices: what the person asked for (1)
    /// What bare paper is brought to, 0…255, every channel.
    public var paperWhite = 240.0
    // MARK: Switches: an on/off for a rule (3)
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
    // MARK: Weights: limits and terms of a score or an energy (23)
    /// The level of bare paper in a cell: this fraction of its pixels are darker.
    public var percentile = 0.8
    /// The most and least a pixel may be scaled by.
    public var maxGain = 3.0
    public var minGain = 0.6
    /// Half-width of the blend across a crease, meters.
    public var creaseBlend = 0.002
    /// Pixels nearer than this to a crease or to the page's edge are not measured, meters.
    public var keepOff = 0.002
    /// A cell this far below its panel's surface, as a fraction, is print, not paper.
    public var printDrop = 0.06
    /// The same for the second pass, which follows soft shadows.
    public var shadowDrop = 0.14
    /// From one cell to the next the light changes by this fraction at most, in any
    /// channel. A greater change is the edge of print.
    public var smoothStep = 0.07
    /// A cell whose red or blue share differs from its panel's by more than this is
    /// coloured print.
    public var tintTolerance = 0.06
    /// Bare paper must be near white: its red and its blue may differ from its
    /// brightness by this fraction at most. Coloured paper is left as it is.
    public var paperRedTolerance = 0.15
    public var paperBlueTolerance = 0.22
    /// At least this fraction of a panel's cells must be bare paper. A page printed all
    /// over (a poster) is left as it is.
    public var minPaperShare = 0.3
    /// How far from where the fold model has a crease its jump is looked for, meters.
    public var creaseReach = 0.025
    /// The least jump taken for a crease the model has (as a fraction), and for one it
    /// does not have.
    public var creaseStep = 0.02
    public var newCreaseStep = 0.03
    /// Across a crease the paper's tint changes little: its red and blue shares by this
    /// much at most. The edge of a band of coloured print changes it more.
    public var creaseTint = 0.06
    /// A crease the model does not have must leave panels at least this wide, meters.
    public var minPanel = 0.025
    /// The least step taken for such a line (as a fraction, over and above the drift on
    /// either side), and the share of the page's strips it must show in.
    public var seamStep = 0.03
    public var seamShare = 0.6
    /// On a page whose depth shows no fold at all, a seam's step must be this large at
    /// least (its middle size over the strips that show it, as a fraction). A curl
    /// shades the paper smoothly, and print set in columns steps the paper's level a
    /// little at each column's edge; on three curled letters with no fold those made
    /// lines of 3.5 to 6.3 %, which were evened into bands across the print. Folds on
    /// the test sheets step 9 to 60 %.
    public var seamStepUnfolded = 0.08
    /// How far from the line the light is followed on each side, meters.
    public var seamReach = 0.05
    /// From one small cell to the next on the way out the paper's level changes by this
    /// at most (log of the ratio) more than it does in the cell before or after, and by
    /// three times this at most. A greater change is the edge of print.
    public var seamSmooth = 0.06
    /// Half-width of the mix of the two sides on the line, meters.
    public var seamBlend = 0.001
    // MARK: Method: a step size, a count or a grid of the arithmetic (1)
    /// Side of a grid cell, meters.
    public var cell = 0.008
    public init() {}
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
}

/// Evens out the light on a flattened page, in place. `page` is the page's outline in
/// pixels (four corners, either winding); only pixels inside it are measured or changed.
/// `creases` are the fold lines, each as two points in pixels, in order across the page.
/// Returns nil, and leaves the picture alone, when there is too little bare paper to go by.
/// `applyBeyond`: the light is also evened this many pixels outside the outline (where
/// the paper's edge lies a little beyond it); it is still measured inside only.
@discardableResult
public func evenShading(_ image: inout RGB8Image, page: [Vec2], creases: [(Vec2, Vec2)],
                        pixelsPerMeter: Double, options: ShadingOptions = ShadingOptions(),
                        applyBeyond: Double = 0) -> ShadingReport? {
    let w = image.width, h = image.height
    guard page.count == countLimit1, w > wLimit2, h > hLimit3, pixelsPerMeter > 0 else { return nil }

    // The page's sides as a·x + b·y + c, positive inside, in pixels.
    var area = 0.0
    for i in 0..<evenShadingLimit4 {
        let a = page[i], b = page[(i + 1) % 4]
        area += a.x * b.y - b.x * a.y
    }
    guard abs(area) > 1 else { return nil }
    let wind = area > 0 ? 1.0 : -1.0
    var sides: [(a: Double, b: Double, c: Double)] = []
    for i in 0..<evenShadingLimit5 {
        let p = page[i], q = page[(i + 1) % 4]
        let dx = q.x - p.x, dy = q.y - p.y
        let len = (dx * dx + dy * dy).squareRoot()
        guard len > 0 else { return nil }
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
    let untouched = options.evenSeams ? image.pixels : []
    // The fold model's own creases, and jumps along them, are its business (panels, and
    // `creasesFromLight`): seams are looked for only the other way.
    var seamWays = [true, false]
    if let f = folds.first { seamWays = [abs(f.b) < abs(f.a)] }
    let seams = options.evenSeams
        ? evenSeams(&image, sides: sides, pixelsPerMeter: pixelsPerMeter, along: seamWays,
                    least: folds.isEmpty ? options.seamStepUnfolded : 0, options: options).count : 0
    if options.findCreases {
        let found = creasesFromLight(image, page: page, sides: sides, folds: folds,
                                     pixelsPerMeter: pixelsPerMeter, options: options)
        folds = found.folds; moved = found.moved; added = found.added
    }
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

    let cell = max(evenShadingValue6, options.cell * pixelsPerMeter)
    let gw = max(1, Int((Double(w) / cell).rounded(.up))), gh = max(1, Int((Double(h) / cell).rounded(.up)))
    let cells = gw * gh
    let keepOff = options.keepOff * pixelsPerMeter

    // MARK: 1. bare paper in every cell of every panel
    let bins = 128
    var hist = [UInt16](repeating: 0, count: panels * cells * 3 * bins)
    var count = [Int32](repeating: 0, count: panels * cells)
    let step = w * h > hLimit7 ? 2 : 1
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
                for f in folds {
                    let d = f.a * fx + f.b * fy + f.c
                    if abs(d) < keepOff { near = true; break }
                    if d > 0 { panel += 1 }
                }
                guard !near else { continue }
                let ci = panel * cells + gy * gw + min(gw - 1, Int(fx / cell))
                let i = (y * w + x) * 3
                let base = ci * 3 * bins
                for ch in 0..<evenShadingLimit8 {
                    let k = base + ch * bins + Int(px[i + ch]) >> 1
                    if hist[k] < UInt16.max { hist[k] += 1 }
                }
                count[ci] += 1
            }
            y += step
        }
    }
    let full = (cell / Double(step)) * (cell / Double(step))
    let minCount = Int32(max(evenShadingValue9, full * fullFactor10))
    // level[panel][channel][cell]; weight[panel][cell]
    var level = [[Double]](repeating: [Double](repeating: 0, count: cells * 3), count: panels)
    var weight = [[Double]](repeating: [Double](repeating: 0, count: cells), count: panels)
    for p in 0..<panels {
        for c in 0..<cells {
            let n = count[p * cells + c]
            guard n >= minCount else { continue }
            let want = Int((Double(n) * options.percentile).rounded(.down))
            for ch in 0..<evenShadingLimit11 {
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
    var field = [[Double]](repeating: [Double](repeating: 0, count: cells * 3), count: panels)
    var paperLevels = [Double](repeating: 0, count: panels)
    var usable = [Bool](repeating: false, count: panels)
    var cellsWithData = 0, notPaper = 0
    for p in 0..<panels {
        let have = (0..<cells).filter { weight[p][$0] > 0 }
        guard have.count >= countLimit15 else { continue }
        // The panel's own tint: the middle red and blue share of its cells.
        let rs = have.map { level[p][$0 * 3] / max(1, lum(p, $0)) }.sorted()
        let bs = have.map { level[p][$0 * 3 + 2] / max(1, lum(p, $0)) }.sorted()
        let rMid = rs[rs.count / 2], bMid = bs[bs.count / 2]
        var keep = have.filter {
            let l = max(1, lum(p, $0))
            return PaperModel.shadingCellOfPanelTint(red: level[p][$0 * 3], blue: level[p][$0 * 3 + 2], light: l,
                                                     rMid: rMid, bMid: bMid, tolerance: options.tintTolerance)
        }
        guard keep.count >= countLimit16 else { continue }
        let neutral = keep
        cellsWithData += have.count
        if abs(rMid - 1) > options.paperRedTolerance || abs(bMid - 1) > options.paperBlueTolerance {
            notPaper += have.count
            continue
        }
        // A surface through the brightness, refitted without the cells that fall below it.
        var coef = [Double](repeating: 0, count: countValue14)
        func terms(_ c: Int, _ order: Int) -> [Double] {
            let x = (Double(c % gw) + 0.5) / Double(gw) * 2 - 1, y = (Double(c / gw) + 0.5) / Double(gh) * 2 - 1
            switch order {
            case 0: return [1]
            case 1: return [1, x, y]
            default: return [1, x, y, x * x, x * y, y * y]
            }
        }
        func value(_ k: [Double], _ c: Int) -> Double {
            let t = terms(c, k.count == 1 ? 0 : (k.count == countLimit17 ? 1 : 2))
            var v = 0.0
            for i in t.indices { v += k[i] * t[i] }
            return v
        }
        func fit(_ ids: [Int], _ get: (Int) -> Double) -> [Double] {
            let order = ids.count >= countLimit18 ? 2 : (ids.count >= countLimit19 ? 1 : 0)
            return leastSquares(ids.map { terms($0, order) }, ids.map(get), ids.map { weight[p][$0] })
                ?? [ids.map(get).reduce(0, +) / Double(ids.count)]
        }
        coef = fit(keep) { lum(p, $0) }
        for _ in 0..<evenShadingLimit18 {
            let next = neutral.filter {
                let f = value(coef, $0), v = lum(p, $0)
                return v >= f * (1 - options.printDrop) && v <= f * fFactor19
            }
            guard next.count >= countLimit20 else { break }
            if next == keep { break }
            keep = next
            coef = fit(keep) { lum(p, $0) }
        }
        if Double(keep.count) < options.minPaperShare * Double(have.count) {
            notPaper += have.count
            continue
        }
        // Every channel through the kept cells; then what is left over, smoothed.
        var follow = neutral.filter {
            let f = value(coef, $0), v = lum(p, $0)
            return v >= f * (1 - options.shadowDrop) && v <= f * fFactor21
        }
        // Light may also change its tint and fall off steeply, as in the valley of a
        // fold. It does so smoothly, where print has an edge: take in, step by step, the
        // cells that differ only a little from a neighbour already taken.
        var taken = [Bool](repeating: false, count: cells)
        for c in follow { taken[c] = true }
        var grew = true, rounds = 0
        while grew, rounds < roundsLimit22 {
            grew = false; rounds += 1
            for c in have where !taken[c] {
                let x = c % gw, y = c / gw
                for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] {
                    guard nx >= 0, nx < gw, ny >= 0, ny < gh, taken[ny * gw + nx] else { continue }
                    let n = ny * gw + nx
                    var close = true
                    for ch in 0..<evenShadingLimit23 {
                        let a = level[p][c * 3 + ch], b = max(1, level[p][n * 3 + ch])
                        if abs(a / b - 1) > options.smoothStep { close = false; break }
                    }
                    if close { taken[c] = true; follow.append(c); grew = true; break }
                }
            }
        }
        let lo = keep.map { lum(p, $0) }.min() ?? 0, hi = keep.map { lum(p, $0) }.max() ?? evenShadingValue24
        var mean = 0.0
        for ch in 0..<evenShadingLimit25 {
            let k = fit(keep) { level[p][$0 * 3 + ch] }
            var ratio = [Double](repeating: 0, count: cells), rw = [Double](repeating: 0, count: cells)
            for c in follow {
                let f = max(1, value(k, c))
                ratio[c] = level[p][c * 3 + ch] / f * weight[p][c]
                rw[c] = weight[p][c]
            }
            blur(&ratio, gw, gh); blur(&rw, gw, gh)
            let chLo = lo * (ch == 0 ? rMid : (ch == 2 ? bMid : 1)) * 0.5
            let chHi = hi * (ch == 0 ? rMid : (ch == 2 ? bMid : 1)) * evenShadingFactor26
            for c in 0..<cells {
                // Where no paper is near, trust the surface alone.
                let q = rw[c] > cLimit27 ? ratio[c] / rw[c] : 1
                let trust = min(1, rw[c] / cFactor28)
                let v = value(k, c) * (1 + (q - 1) * trust)
                field[p][c * 3 + ch] = min(max(v, max(evenShadingValue29, chLo)), max(chHi, evenShadingValue30))
            }
            if ch == 1 { mean = keep.map { level[p][$0 * 3 + 1] }.reduce(0, +) / Double(keep.count) }
        }
        paperLevels[p] = mean
        usable[p] = true
    }
    // White paper over most of the page, or nothing is done.
    guard usable.contains(true), Double(notPaper) <= notPaperLimit31 * Double(cellsWithData) else {
        if seams > 0 { image.pixels = untouched }
        return nil
    }
    // A panel with no paper to go by (a sliver) borrows its neighbour's light.
    for p in 0..<panels where !usable[p] {
        var best: Int?
        for q in 0..<panels where usable[q] {
            if best == nil || abs(q - p) < abs(best! - p) { best = q }
        }
        if let q = best { field[p] = field[q]; paperLevels[p] = paperLevels[q] }
    }

    // MARK: 3. divide
    let blend = max(1.0, options.creaseBlend * pixelsPerMeter)
    let white = options.paperWhite
    // Room above paper white for what is brighter than paper; none when it is not wanted.
    let room = options.softWhite ? whiteOffset32 - white : 0
    let flat = field.flatMap { $0 }
    let foldCount = folds.count
    let foldLines = folds, sideLines = sides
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
                            let d = f.a * fx + f.b * fy + f.c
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
                            mix = u * u * (evenShadingValue33 - 2 * u)
                        }
                        for ch in 0..<evenShadingLimit34 {
                            var l: Double
                            if mix >= 0 {
                                l = light(nearFold, c00, c10, c01, c11, ax, ay, ch) * (1 - mix)
                                    + light(nearFold + 1, c00, c10, c01, c11, ax, ay, ch) * mix
                            } else {
                                l = light(panel, c00, c10, c01, c11, ax, ay, ch)
                            }
                            l = max(l, 1)
                            let gain = min(options.maxGain, max(options.minGain, white / l))
                            var v = Double(px[i + ch]) * gain
                            if v > white, room > 0 { v = white + room * (1 - exp((white - v) / room)) }
                            px[i + ch] = v >= vLimit35 ? 255 : UInt8(v + 0.5)
                        }
                    }
                }
            }
        }
    }
    return ShadingReport(panels: panels, creasesMoved: moved, creasesAdded: added, seams: seams,
                         paperLevels: paperLevels.map { ($0 * evenShadingFactor36).rounded() / evenShadingFactor37 })
}

/// Where the paper's brightness jumps along a line right across the page: the creases,
/// as the light shows them. Each crease of `folds` is moved to the jump nearest it, if
/// there is one; a jump with no crease near it is added as one, if it runs the whole way
/// across, leaves wide panels and makes no more than three creases (four panels).
/// With no creases given, both of the page's directions are tried.
/// `seen` says of each crease returned what the light showed: the crease of `folds` it
/// stands for (nil for one added), the size of the jump (0 when none was found and the
/// crease is as given), and whether the jump ran right across the page.
func creasesFromLight(_ image: RGB8Image, page: [Vec2], sides: [(a: Double, b: Double, c: Double)],
                      folds: [(a: Double, b: Double, c: Double)], pixelsPerMeter: Double,
                      options: ShadingOptions, note: ((String) -> Void)? = nil)
    -> (folds: [(a: Double, b: Double, c: Double)], moved: Int, added: Int, seen: [LightSeen]) {
    let w = image.width, h = image.height
    let keepOff = options.keepOff * pixelsPerMeter
    let bin = max(creasesFromLightValue38, pixelsPerMeterFactor39 * pixelsPerMeter)
    let strips = 8, levels = 64, gap = 1, span = 4

    struct Jump { var at: Double; var slope: Double; var size: Double; var allAcross: Bool }
    /// Jumps across the direction (nx, ny), as offsets n·p, strongest first.
    func jumps(_ nx: Double, _ ny: Double) -> (list: [Jump], lo: Double, hi: Double) {
        let ux = -ny, uy = nx
        let ds = page.map { nx * $0.x + ny * $0.y }, us = page.map { ux * $0.x + uy * $0.y }
        let dLo = ds.min()!, dHi = ds.max()!, uLo = us.min()!, uHi = us.max()!
        let nb = Int((dHi - dLo) / bin) + 1
        guard nb > nbLimit40 * (gap + span), uHi > uLo else { return ([], dLo, dHi) }
        var hist = [UInt16](repeating: 0, count: strips * nb * 3 * levels)
        var count = [Int32](repeating: 0, count: strips * nb)
        let step = w * h > hLimit41 ? 2 : 1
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
                    for ch in 0..<jumpsLimit42 {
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
                guard n >= nLimit43 else { continue }
                let want = Int(Double(n) * options.percentile)
                var v = [0.0, 0.0, 0.0]
                for ch in 0..<jumpsLimit44 {
                    let l = paperBin(hist, base: (k * nb + b) * 3 * levels + ch * levels, bins: levels, want: want)
                    v[ch] = Double(l) * lFactor45 + 2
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
                stepOf[k][b] = log(max(1, r.l) / max(1, l.l))
                tintOf[k][b] = max(abs(r.r - l.r), abs(r.b - l.b))
            }
        }
        var whole = [Double](repeating: 0, count: nb)
        var allAcross = [Bool](repeating: false, count: nb)
        for b in 0..<nb {
            let v = (0..<strips).compactMap { stepOf[$0][b] }
            guard v.count >= countLimit47 else { continue }
            let m = median(v)
            let agree = v.filter { $0 * m > 0 && abs($0) >= 0.5 * abs(m) }.count
            let tint = median((0..<strips).filter { stepOf[$0][b] != nil }.map { tintOf[$0][b] })
            // A jump in brightness right across the page, with little change of tint.
            if Double(agree) >= agreeLimit47 * Double(v.count), tint <= options.creaseTint {
                whole[b] = m
                allAcross[b] = v.count >= strips - 1 && agree >= v.count - 1
            }
        }
        var list: [Jump] = []
        for b in 0..<nb where abs(whole[b]) >= options.creaseStep {
            var top = true
            for o in max(0, b - 4)...min(nb - 1, b + 4) where abs(whole[o]) > abs(whole[b]) { top = false }
            guard top else { continue }
            // Each strip's own place for it, and a line through them.
            var pts: [(u: Double, d: Double)] = []
            for k in 0..<strips {
                var best: Int?
                for o in max(0, b - 3)...min(nb - 1, b + 3) {
                    guard let v = stepOf[k][o], v * whole[b] > 0, abs(v) >= vLimit48 else { continue }
                    if best == nil || abs(v) > abs(stepOf[k][best!]!) { best = o }
                }
                if let o = best {
                    pts.append((uLo + (Double(k) + 0.5) / Double(strips) * (uHi - uLo), dLo + Double(o) * bin))
                }
            }
            var at = dLo + Double(b) * bin, slope = 0.0
            if pts.count >= countLimit49 {
                let um = pts.map { $0.u }.reduce(0, +) / Double(pts.count)
                let dm = pts.map { $0.d }.reduce(0, +) / Double(pts.count)
                var suu = 0.0, sud = 0.0
                for p in pts { suu += (p.u - um) * (p.u - um); sud += (p.u - um) * (p.d - dm) }
                if suu > 0 {
                    slope = max(-0.04, min(jumpsValue50, sud / suu))
                    at = dm - slope * um
                }
            }
            list.append(Jump(at: at, slope: pts.count >= countLimit51 ? slope : 0, size: abs(whole[b]), allAcross: allAcross[b]))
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
    let cx = page.map { $0.x }.reduce(0, +) / creasesFromLightFactor52, cy = page.map { $0.y }.reduce(0, +) / creasesFromLightFactor53
    let reach = options.creaseReach * pixelsPerMeter, minPanel = options.minPanel * pixelsPerMeter

    func settle(_ nx: Double, _ ny: Double, _ given: [(a: Double, b: Double, c: Double)])
        -> (folds: [(a: Double, b: Double, c: Double)], moved: Int, added: Int, weight: Double, seen: [LightSeen]) {
        let found = jumps(nx, ny)
        let ux = -ny, uy = nx
        let uMid = ux * cx + uy * cy
        func offset(_ j: Jump) -> Double { j.at + j.slope * uMid }   // at the page's middle
        if let note = note {
            let mm = pixelsPerMeterFactor54 / pixelsPerMeter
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
        for (gi, f) in given.enumerated() {
            // Where the given crease crosses the page's middle, as an offset along n.
            let d = f.a * cx + f.b * cy + f.c
            let along = f.a * nx + f.b * ny
            let here = nx * cx + ny * cy - d * along
            var best: Int?
            for (i, j) in found.list.enumerated() where !used.contains(i) && abs(offset(j) - here) <= reach {
                if best == nil || j.size > found.list[best!].size { best = i }
            }
            if let i = best {
                used.insert(i); moved += 1; weight += found.list[i].size
                out.append(line(nx, ny, found.list[i])); places.append(offset(found.list[i]))
                seen.append(LightSeen(given: gi, step: found.list[i].size, allAcross: found.list[i].allAcross))
            } else {
                out.append(f); places.append(here)
                seen.append(LightSeen(given: gi, step: 0, allAcross: false))
            }
        }
        var added = 0
        for (i, j) in found.list.enumerated() where !used.contains(i) && j.allAcross && j.size >= options.newCreaseStep {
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
    for i in 0..<n { a[i][i] += leastSquaresValue55 }
    for col in 0..<n {
        var pivot = col
        for r in col + 1..<n where abs(a[r][col]) > abs(a[pivot][col]) { pivot = r }
        guard abs(a[pivot][col]) > colLimit56 else { return nil }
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
                t[y * gw + x] = lFactor57 * l + 0.5 * v[y * gw + x] + xOffset58 * r
            }
        }
        for y in 0..<gh {
            for x in 0..<gw {
                let u = t[max(0, y - 1) * gw + x], d = t[min(gh - 1, y + 1) * gw + x]
                v[y * gw + x] = uFactor59 * u + 0.5 * t[y * gw + x] + xOffset60 * d
            }
        }
    }
}
