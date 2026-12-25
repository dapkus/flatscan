import Foundation

// An open book in the flattened picture: is the picture a spread of two pages, and where is
// its gutter (docs/STAGES.md, "Books as pages").
//
// The model. A spread is two pages of one height that meet along a gutter. The gutter runs
// across the picture's short side, near its middle. Along it the paper lies in a valley, the
// picture shows one line the whole height with a page's own light on each side, and the print of
// both pages runs towards it and stops short at an inner margin. A sheet that was folded in two
// differs by its print: it runs across the fold, or along it.
//
// The frame is that of the outline judge (OutlineJudge.swift): proposers put forward gutter
// lines, each candidate is measured by the same evidence terms, one score orders them, and the
// first is the gutter if its score reaches `SpreadLimits.splitScore`. Nothing here knows any
// book or test sheet. The flattened picture is never changed: the pages are cut from it.

/// Settled numbers of the spread model. Lengths in millimetres of paper.
enum SpreadLimits {
    /// The picture is read at about this many pixels a millimetre (print needs no more to be traced).
    static let readPixelsPerMM = 4.0
    /// The gutter is looked for within this share of the long side, either way from its middle.
    static let gutterOffMiddleShare = 0.15
    /// The head and tail of the picture are left out by this share: the gutter runs out there.
    static let endSkipShare = 0.08
    /// The gutter is followed in this many bands from head to tail.
    static let bands = 12
    /// A proposer's place in a band may be this far from its line through all bands and still count, mm.
    static let bandSlackMM = 2.5
    /// The paper at a gutter lies this far or more under the paper to both sides, mm (the judge's `gutterValleyDeepMM`).
    static let valleyDeepMM = 3.0
    /// The paper to either side is read between these distances from the line, mm (the judge's `gutterShoulderMM`).
    static let shoulderMM = 20.0...40.0
    /// The valley's bottom is looked for this far either side of a line, mm: depth places a gutter no closer.
    static let valleyReachMM = 8.0
    /// The corridor between two pages' print: a column belongs to it where under this share of it is ink, in all bands but one.
    static let clearInkShare = 0.02
    /// The picture's line is looked for this far either side of a line that depth or the print proposed, mm.
    static let lineNearMM = 10.0
    /// The picture's line at a gutter: the step in brightness across it is read this far either side, mm.
    static let lineReachMM = 1.0
    /// A step of this many levels (of 255), held in the middle band of the bands, is a full line.
    static let lineFullLevels = 60.0
    /// A band holds the line when its step there is this many levels or more.
    static let lineHeldLevels = 8.0
    /// The picture's line proposer puts forward this many lines at most, no two nearer than `lineApartMM`.
    static let linesProposed = 4
    static let lineApartMM = 4.0
    /// A valley this deep at the line itself is a full valley, mm; it is read this far either side, mm.
    static let valleyFullMM = 15.0
    static let valleyAtLineMM = 3.0
    /// The inner margins: print that ends this far from the line is a full margin on its side, mm.
    static let marginFullMM = 8.0
    /// A side's margin is read from the ends of this many lines of print or more; fewer do not say.
    static let marginLines = 3
    /// The paper's brightness on each side of the line is read between these distances from it, mm,
    /// and a difference of `sideStepFullLevels` is a full step from one page to the other.
    static let sideStepMM = 2.0...5.0
    static let sideStepFullLevels = 40.0
    /// A line of print belongs to a page's side of the gutter when it ends within this of the line, mm.
    static let printNearMM = 45.0
    /// A line of print crosses the gutter when it runs this far past it on both sides, mm.
    static let printCrossMM = 4.0
    /// This many lines of print on a side are a full page of print.
    static let printFullLines = 6.0
    /// This many lines across the gutter are print that runs across it in full.
    static let crossFullLines = 3.0
    /// The weights of the terms of `SpreadEvidence`: a logistic fit of "this candidate is the gutter" on the
    /// dev scans' gutters marked by eye (51 spreads, 73 other pages), rounded to 0.05. Each document left out
    /// in turn, no weight moved by more than 0.3.
    static let weights: [String: Double] = [
        "valley": 1.75, "valleyDepth": 1.0, "line": 1.2, "lineHeld": 1.2, "margin": 2.05, "sideStep": 0.9,
        "printBoth": 0.45, "printCrosses": -1.35, "printAlong": -0.85, "offMiddle": -1.35,
    ]
    /// The score the first candidate needs for the picture to be split. The fit's own threshold is 4.35; the
    /// highest other page on dev scored 3.9 and the lowest rightly placed spread 4.8, and the threshold is
    /// set in that gap nearer the spreads, since a sheet cut in two costs more than a spread left whole.
    /// With each document left out in turn: 49 of 51 spreads split, 47 of them at the marked gutter, and
    /// none of 73 other pages.
    static let splitScore = 4.6
}

/// What was measured of one candidate gutter line. Each term is 0 to 1.
public struct SpreadEvidence: Codable, Equatable {
    /// Share of the bands in which the paper at the line lies in a valley of the heights.
    public var valley = 0.0
    /// The valley's depth, mm (median over the bands; 0 with no depth).
    public var valleyMM = 0.0
    /// The valley's depth at the line itself, as a share of `valleyFullMM`.
    public var valleyDepth = 0.0
    /// The picture's own line along the candidate: its step in brightness, as a share of a full line.
    public var line = 0.0
    /// Share of the bands that hold that line.
    public var lineHeld = 0.0
    /// The inner margins: how far each page's print ends from the line, as a share of `marginFullMM`,
    /// the two sides counting half each. A side with too little print to say counts nothing.
    public var margin = 0.0
    /// How much the paper's brightness differs between the two sides of the line, as a share of `sideStepFullLevels`.
    public var sideStep = 0.0
    /// Lines of print that end short of the line, on the side with fewer, as a share of a full page.
    public var printBoth = 0.0
    /// Lines of print that run across the line, as a share of `crossFullLines`.
    public var printCrosses = 0.0
    /// Share of the picture's print (by length) that runs along the line and not towards it.
    public var printAlong = 0.0
    /// How far the line is from the middle, as a share of `gutterOffMiddleShare`.
    public var offMiddle = 0.0

    public var terms: [(name: String, value: Double)] {
        [("valley", valley), ("valleyDepth", valleyDepth), ("line", line), ("lineHeld", lineHeld),
         ("margin", margin), ("sideStep", sideStep), ("printBoth", printBoth),
         ("printCrosses", printCrosses), ("printAlong", printAlong), ("offMiddle", offMiddle)]
    }

    public var score: Double {
        terms.reduce(0) { $0 + (SpreadLimits.weights[$1.name] ?? 0) * $1.value }
    }
}

/// One candidate gutter: a straight line from the picture's head to its tail.
public struct GutterCandidate: Codable, Equatable {
    /// What put it forward: "valley", "crease", "line", "corridor" or "middle"; with "+line", the picture's line near that.
    public var source: String
    /// Where it meets the picture's first and last row (or column, for axis "y"), pixels along the axis.
    public var start: Double
    public var end: Double
    public var evidence: SpreadEvidence
    public var score: Double
}

/// What the spread stage found, in the coordinates of the picture it read.
public struct SpreadReport: Codable, Equatable {
    /// True: the picture is a spread and is cut in two at `gutter`.
    public var split: Bool
    /// "x": the gutter runs down the picture and the pages lie side by side; "y": it runs across.
    public var axis: String
    /// The picture's size along the axis, pixels.
    public var extent: Int
    /// The gutter of the first candidate: where it meets the picture's first and last row (column), in pixels
    /// along the axis from the picture's edge (pixel k lies from k to k + 1).
    public var gutter: [Double]
    public var score: Double
    public var source: String
    public var evidence: SpreadEvidence
    /// Plain words: why it was split or left whole.
    public var why: String
    /// Every candidate weighed, best first. For a developer and for fitting the weights by script
    /// (`flatscan-analyze --spread-log`); nil in `flatten.json`.
    public var candidates: [GutterCandidate]?
    /// The outer edge of each page, in the order of the pages, where the page ends short of the outline (a
    /// page block or a cover shows beyond it: PageOfBook.swift); nil for a page as wide as the outline has it.
    public var pageEdges: [PageOuterEdge?]? = nil

    /// The same after the picture is turned a quarter turn clockwise (`RGB8Image.rotatedClockwise`):
    /// a gutter that ran down the picture runs across it, with its ends changed over and the pages in the
    /// same order; one that ran across runs down, counted from the other side, and the pages change places.
    /// `height` is the picture's before the turn.
    public func turnedClockwise(height: Int) -> SpreadReport {
        var r = self
        func turn(_ a: Double, _ b: Double) -> [Double] {
            // axis x: the line x(y) becomes y'(x') = x with x' = height - 1 - y: ends swap.
            // axis y: the line y(x) becomes x'(y') = height - y with y' = x: ends keep their order.
            // (Places along the axis are counted from the picture's edge: pixel k lies from k to k + 1.)
            axis == "x" ? [b, a] : [Double(height) - a, Double(height) - b]
        }
        r.axis = axis == "x" ? "y" : "x"
        r.gutter = turn(gutter[0], gutter[1])
        r.candidates = candidates?.map { c in
            var t = c
            let g = turn(c.start, c.end)
            t.start = g[0]; t.end = g[1]
            return t
        }
        if let edges = pageEdges, edges.count == 2 {
            let turned = edges.map { e -> PageOuterEdge? in
                guard let e else { return nil }
                var t = e
                t.at = axis == "x" ? e.at.reversed() : e.at.map { Double(height) - $0 }
                return t
            }
            r.pageEdges = axis == "x" ? turned : turned.reversed()
        }
        return r
    }

    /// The gutter's place as a share of the axis, at its middle.
    public var gutterShare: Double { (gutter[0] + gutter[1]) / 2 / Double(max(1, extent)) }
}

/// The paper's height over the flattened picture, on a coarse grid: millimetres towards the camera
/// from one plane through the page. Nil where the surface is not known.
struct HeightGrid {
    /// Picture pixels between grid points.
    var cell: Double
    var columns: Int, rows: Int
    var heightsMM: [Double?]

    func at(x: Double, y: Double) -> Double? {
        let i = Int((x / cell).rounded()), j = Int((y / cell).rounded())
        guard i >= 0, j >= 0, i < columns, j < rows else { return nil }
        return heightsMM[j * columns + i]
    }
}

/// The picture as the spread model reads it: small, grey, with the gutter running down it.
private struct SpreadView {
    var w: Int, h: Int
    var lum: [Double]
    var ink: [Bool]
    /// View pixels per millimetre, and picture pixels per view pixel.
    var ppm: Double
    var factor: Double
    /// True when the view is the picture with x and y changed over (a tall picture).
    var transposed: Bool
    var heights: HeightGrid?

    func heightMM(_ x: Double, _ y: Double) -> Double? {
        let px = (x + 0.5) * factor, py = (y + 0.5) * factor
        return transposed ? heights?.at(x: py, y: px) : heights?.at(x: px, y: py)
    }
}

/// A straight line through (y, x) points, robust to a few bands that strayed: least squares, then
/// again without the points further off than `slack`. Nil with under half the points left.
private func lineThrough(_ pts: [(y: Double, x: Double)], slack: Double) -> (a: Double, b: Double, kept: Int)? {
    func fit(_ p: [(y: Double, x: Double)]) -> (a: Double, b: Double)? {
        guard p.count >= 2 else { return nil }
        let n = Double(p.count)
        let my = p.reduce(0) { $0 + $1.y } / n, mx = p.reduce(0) { $0 + $1.x } / n
        var syy = 0.0, syx = 0.0
        for q in p { syy += (q.y - my) * (q.y - my); syx += (q.y - my) * (q.x - mx) }
        guard syy > 0 else { return nil }
        let a = syx / syy
        return (a, mx - a * my)
    }
    guard pts.count >= 4 else { return nil }
    // Start from the median place, level: a few wild bands do not tilt it.
    let mid = median(pts.map(\.x))
    var keep = pts.filter { abs($0.x - mid) <= 4 * slack }
    guard var f = fit(keep) else { return nil }
    for _ in 0..<3 {
        keep = pts.filter { abs(f.a * $0.y + f.b - $0.x) <= slack }
        guard keep.count * 2 >= pts.count, let g = fit(keep) else { return nil }
        f = g
    }
    return (f.a, f.b, keep.count)
}

/// Looks for the gutter of a spread in a flattened picture. `creases` are the sharp folds of the
/// depth fit, each as two points on it in picture pixels. Nil for a picture too small to say.
func findSpread(_ picture: RGB8Image, mmPerPixel: Double, heights: HeightGrid?, creases: [(Vec2, Vec2)]) -> SpreadReport? {
    let L = SpreadLimits.self
    let f = max(1, Int((1 / mmPerPixel / L.readPixelsPerMM).rounded(.down)))
    var small = boxDownsample(picture, factor: f)
    let transposed = picture.height > picture.width
    if transposed {
        var t = RGB8Image(width: small.height, height: small.width)
        for y in 0..<small.height { for x in 0..<small.width {
            let s = (y * small.width + x) * 3, d = (x * t.width + y) * 3
            t.pixels[d] = small.pixels[s]; t.pixels[d + 1] = small.pixels[s + 1]; t.pixels[d + 2] = small.pixels[s + 2]
        } }
        small = t
    }
    let w = small.width, h = small.height
    let mm = mmPerPixel * Double(f)
    let ppm = 1 / mm
    guard w >= 64, h >= 64 else { return nil }
    let view = SpreadView(w: w, h: h, lum: LightMap(small).lum,
                          ink: inkMap(small, mmPerPixel: mm, darkShare: LineScoreLimits.darkShare),
                          ppm: ppm, factor: Double(f), transposed: transposed, heights: heights)

    // The bands, head to tail.
    let y0 = Int(L.endSkipShare * Double(h)), y1 = h - y0
    let nb = L.bands
    let bandRows = (0..<nb).map { (y0 + (y1 - y0) * $0 / nb)..<(y0 + (y1 - y0) * ($0 + 1) / nb) }
    let bandMid = bandRows.map { 0.5 * Double($0.lowerBound + $0.upperBound) }
    let xa = Int((0.5 - L.gutterOffMiddleShare) * Double(w)), xb = Int((0.5 + L.gutterOffMiddleShare) * Double(w))

    // In each band and column: the step in brightness across the column, the share of ink, the paper's height.
    var step = [[Double]](repeating: [Double](repeating: 0, count: w), count: nb)
    var inkShare = [[Double]](repeating: [Double](repeating: 0, count: w), count: nb)
    var height = [[Double?]](repeating: [Double?](repeating: nil, count: w), count: nb)
    for b in 0..<nb {
        let rows = bandRows[b], n = Double(rows.count)
        for x in 1..<(w - 1) {
            var e = 0.0, k = 0.0
            for y in rows {
                e += abs(view.lum[y * w + x + 1] - view.lum[y * w + x - 1])
                if view.ink[y * w + x] { k += 1 }
            }
            step[b][x] = e / n; inkShare[b][x] = k / n
        }
        if heights != nil {
            for x in 0..<w {
                var hs: [Double] = []
                for y in stride(from: rows.lowerBound, to: rows.upperBound, by: max(1, rows.count / 4)) {
                    if let v = view.heightMM(Double(x), Double(y)) { hs.append(v) }
                }
                if !hs.isEmpty { height[b][x] = median(hs) }
            }
        }
    }
    /// How far the paper at column x of band b lies under both shoulders, mm; nil where depth cannot say.
    func valleyAt(_ b: Int, _ x: Int) -> Double? {
        guard x >= 0, x < w, let here = height[b][x] else { return nil }
        var sides: [Double] = []
        for sign in [-1.0, 1.0] {
            var hs: [Double] = []
            var o = L.shoulderMM.lowerBound
            while o <= L.shoulderMM.upperBound {
                let sx = x + Int((sign * o * ppm).rounded())
                if sx >= 0, sx < w, let v = height[b][sx] { hs.append(v) }
                o += 4
            }
            guard !hs.isEmpty else { return nil }
            sides.append(median(hs))
        }
        return min(sides[0], sides[1]) - here
    }

    // The print's lines: towards the gutter (along x) and along it.
    let lineOptions = LineScoreOptions()
    let across = tracePrint(ink: view.ink, w: w, h: h, mmPerPixel: mm, alongX: true, options: lineOptions)
    let along = tracePrint(ink: view.ink, w: w, h: h, mmPerPixel: mm, alongX: false, options: lineOptions)
    func length(_ ls: [TextLine]) -> Double { ls.reduce(0) { $0 + ($1.along.last ?? 0) - ($1.along.first ?? 0) } }
    let acrossMM = length(across), alongMM = length(along)
    let printAlong = acrossMM + alongMM > 0 ? alongMM / (acrossMM + alongMM) : 0
    // Each line towards the gutter: where it starts and ends along x, and its height in the picture, mm.
    let spans = across.compactMap { l -> (x0: Double, x1: Double, y: Double)? in
        guard let a = l.along.first, let b = l.along.last, !l.across.isEmpty else { return nil }
        return (a, b, median(l.across))
    }

    /// The evidence of the line x = a·y + b (view pixels).
    func measure(a: Double, b: Double) -> SpreadEvidence {
        var e = SpreadEvidence()
        var deep = 0, depths: [Double] = [], known = 0
        var steps: [Double] = [], atLine: [Double] = [], sides: [Double] = []
        let tight = max(1, Int((L.valleyAtLineMM * ppm).rounded()))
        let s0 = max(1, Int((L.sideStepMM.lowerBound * ppm).rounded())), s1 = max(s0 + 1, Int((L.sideStepMM.upperBound * ppm).rounded()))
        let reach = Int((L.valleyReachMM * ppm).rounded())
        let lr = max(1, Int((L.lineReachMM * ppm).rounded()))
        for i in 0..<nb {
            let x = Int((a * bandMid[i] + b).rounded())
            guard x - lr >= 1, x + lr < w - 1 else { continue }
            // The valley's bottom near the line.
            var best: Double? = nil
            for dx in stride(from: -reach, through: reach, by: 2) {
                if let v = valleyAt(i, x + dx) { best = max(best ?? -.infinity, v) }
            }
            if let v = best {
                known += 1; depths.append(v)
                if v >= L.valleyDeepMM { deep += 1 }
            }
            var here: Double? = nil
            for dx in -tight...tight { if let v = valleyAt(i, x + dx) { here = max(here ?? -.infinity, v) } }
            if let v = here { atLine.append(v) }
            if x - s1 >= 0, x + s1 < w {
                var l = 0.0, r = 0.0
                for y in bandRows[i] { for dx in s0...s1 { l += view.lum[y * w + x - dx]; r += view.lum[y * w + x + dx] } }
                sides.append(abs(l - r) / Double(bandRows[i].count * (s1 - s0 + 1)))
            }
            var s = 0.0
            for dx in -lr...lr { s = max(s, step[i][x + dx]) }
            steps.append(s)
        }
        e.valley = known > 0 ? Double(deep) / Double(nb) : 0
        e.valleyMM = (median(depths) * 10).rounded() / 10
        e.line = min(1, median(steps) / L.lineFullLevels)
        e.lineHeld = Double(steps.filter { $0 >= L.lineHeldLevels }.count) / Double(nb)
        e.valleyDepth = atLine.isEmpty ? 0 : min(1, max(0, median(atLine)) / L.valleyFullMM)
        e.sideStep = sides.isEmpty ? 0 : min(1, median(sides) / L.sideStepFullLevels)
        var left = 0, right = 0, crossing = 0
        var gapLeft: [Double] = [], gapRight: [Double] = []
        for s in spans {
            let g = (a * (s.y * ppm) + b) * mm
            // A line across the gutter leaves no margin on either side.
            if s.x0 < g - L.printCrossMM, s.x1 > g + L.printCrossMM { crossing += 1; gapLeft.append(0); gapRight.append(0) }
            else if s.x1 <= g + L.printCrossMM, s.x1 >= g - L.printNearMM { left += 1; gapLeft.append(g - s.x1) }
            else if s.x0 >= g - L.printCrossMM, s.x0 <= g + L.printNearMM { right += 1; gapRight.append(s.x0 - g) }
        }
        // Each side's margin, where it has print enough to say; the two sides count half each.
        let sideMargins = [gapLeft, gapRight].map { $0.count >= L.marginLines ? min(1, max(0, median($0)) / L.marginFullMM) : 0 }
        e.margin = 0.5 * (sideMargins[0] + sideMargins[1])
        e.printBoth = min(1, Double(min(left, right)) / L.printFullLines)
        e.printCrosses = min(1, Double(crossing) / L.crossFullLines)
        e.printAlong = printAlong
        let midX = a * 0.5 * Double(h) + b
        e.offMiddle = min(1, abs(midX / Double(w) - 0.5) / L.gutterOffMiddleShare)
        func r3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
        e.valley = r3(e.valley); e.line = r3(e.line); e.printBoth = r3(e.printBoth)
        e.valleyDepth = r3(e.valleyDepth); e.lineHeld = r3(e.lineHeld); e.margin = r3(e.margin); e.sideStep = r3(e.sideStep)
        e.printCrosses = r3(e.printCrosses); e.printAlong = r3(e.printAlong); e.offMiddle = r3(e.offMiddle)
        return e
    }

    // The proposers. Each gives a line x = a·y + b, or nothing.
    var proposed: [(source: String, a: Double, b: Double)] = []
    let slack = L.bandSlackMM * ppm
    /// A line through the place each band puts first, near the line x = a·y + b.
    func followed(a: Double = 0, _ b: Double, reachMM: Double, _ value: (Int, Int) -> Double?) -> (a: Double, b: Double)? {
        let r = Int((reachMM * ppm).rounded())
        var pts: [(y: Double, x: Double)] = []
        for i in 0..<nb {
            var best: (v: Double, x: Int)? = nil
            let start = Int((a * bandMid[i] + b).rounded())
            guard max(xa, start - r) <= min(xb, start + r) else { continue }
            for x in max(xa, start - r)...min(xb, start + r) {
                if let v = value(i, x), v > (best?.v ?? -.infinity) { best = (v, x) }
            }
            if let p = best { pts.append((bandMid[i], Double(p.x))) }
        }
        return lineThrough(pts, slack: slack).map { ($0.a, $0.b) }
    }
    /// The column where a per-band measure, taken as its median over the bands, is highest.
    func bestColumn(_ value: (Int, Int) -> Double?) -> Int? {
        var best: (v: Double, x: Int)? = nil
        for x in xa...xb {
            let vs = (0..<nb).compactMap { value($0, x) }
            guard vs.count * 2 >= nb else { continue }
            let m = median(vs)
            if m > (best?.v ?? -.infinity) { best = (m, x) }
        }
        return best?.x
    }
    // The valley of the heights.
    if heights != nil, let x = bestColumn({ valleyAt($0, $1) }),
       let l = followed(Double(x), reachMM: L.valleyReachMM, { valleyAt($0, $1) }) {
        proposed.append(("valley", l.a, l.b))
    }
    // The sharp folds of the depth fit.
    for c in creases {
        var p = c.0, q = c.1
        if transposed { p = Vec2(p.y, p.x); q = Vec2(q.y, q.x) }
        p = Vec2(p.x / Double(f), p.y / Double(f)); q = Vec2(q.x / Double(f), q.y / Double(f))
        guard abs(q.y - p.y) > 1 else { continue }
        let a = (q.x - p.x) / (q.y - p.y), b = p.x - a * p.y
        let midX = a * 0.5 * Double(h) + b
        if midX >= Double(xa), midX <= Double(xb) { proposed.append(("crease", a, b)) }
    }
    // The picture's own line: the strongest step in brightness that holds from head to tail.
    func smoothedStep(_ b: Int, _ x: Int) -> Double? { x >= 1 && x < w - 1 ? (step[b][x - 1] + step[b][x] + step[b][x + 1]) / 3 : nil }
    var stepColumn = [Double](repeating: 0, count: w)
    for x in xa...xb { stepColumn[x] = median((0..<nb).compactMap { smoothedStep($0, x) }) }
    var taken: [Int] = []
    let apart = max(1, Int((L.lineApartMM * ppm).rounded()))
    while taken.count < L.linesProposed {
        var best: (v: Double, x: Int)? = nil
        for x in xa...xb where stepColumn[x] > (best?.v ?? 0) && !taken.contains(where: { abs($0 - x) < apart }) { best = (stepColumn[x], x) }
        guard let p = best else { break }
        taken.append(p.x)
        if let l = followed(Double(p.x), reachMM: 3 * L.lineReachMM, smoothedStep) { proposed.append(("line", l.a, l.b)) }
    }
    // The corridor with no print: the widest run of columns clear in nearly every band.
    var clearColumn = [Bool](repeating: false, count: w)
    for x in xa...xb {
        var n = 0
        for b in 0..<nb where inkShare[b][x] < L.clearInkShare { n += 1 }
        clearColumn[x] = n >= nb - 1
    }
    var run: (from: Int, to: Int)? = nil, widest: (from: Int, to: Int)? = nil
    for x in xa...(xb + 1) {
        if x <= xb, clearColumn[x] {
            run = (run?.from ?? x, x)
        } else if let r = run {
            if r.to - r.from > (widest.map { $0.to - $0.from } ?? -1) { widest = r }
            run = nil
        }
    }
    if let c = widest { proposed.append(("corridor", 0, 0.5 * Double(c.from + c.to))) }
    // The outline's middle.
    proposed.append(("middle", 0, 0.5 * Double(w)))
    // Depth and the print place a gutter to a centimetre; the picture's line near each of their lines places it.
    for p in proposed where p.source != "line" {
        if let l = followed(a: p.a, p.b, reachMM: L.lineNearMM, smoothedStep) { proposed.append((p.source + "+line", l.a, l.b)) }
    }

    let extent = transposed ? picture.height : picture.width
    let span = Double(transposed ? picture.width : picture.height)
    var candidates: [GutterCandidate] = proposed.map { p in
        let e = measure(a: p.a, b: p.b)
        // Back to picture pixels: where the line meets the first and last row.
        let start = (p.b + 0.5) * Double(f), end = (p.a * (span / Double(f)) + p.b + 0.5) * Double(f)
        return GutterCandidate(source: p.source, start: (start * 10).rounded() / 10, end: (end * 10).rounded() / 10,
                               evidence: e, score: (e.score * 1000).rounded() / 1000)
    }
    // Best first; a tie goes to the proposer named first.
    candidates = candidates.enumerated().sorted { $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset }.map(\.element)
    guard let first = candidates.first else { return nil }
    let split = first.score >= L.splitScore
    let why = split
        ? String(format: "a gutter at %.0f%% of the picture (%@): score %.2f", 100 * (first.start + first.end) / 2 / Double(extent), first.source, first.score)
        : String(format: "no gutter: the best line scores %.2f, under %.2f", first.score, L.splitScore)
    return SpreadReport(split: split, axis: transposed ? "y" : "x", extent: extent, gutter: [first.start, first.end],
                        score: first.score, source: first.source, evidence: first.evidence, why: why, candidates: candidates)
}

/// One page cut from a spread: its picture, and the numbers of that picture.
public struct SpreadPage {
    public var image: RGB8Image
    public var summary: FlattenSummary
}

/// The two pages of a spread, cut from its picture at the gutter: first the one on the low side of the
/// axis (the left page of a picture the right way up; the top one when the gutter runs across). Each
/// page is the picture from its outer edge, where one was found (`pageEdges`), or else from the picture's
/// border, up to the gutter line; where a line leans, what lies past it is painted the colour the picture
/// is painted outside its page (white when it has none). Every pixel between the pages' outer edges is in
/// one page or the other, and what lies beyond them stays in the whole picture. Empty unless `spread.split`, and when `picture`
/// is not the size the report was made for.
public func cutSpreadPages(_ picture: RGB8Image, _ spread: SpreadReport) -> [RGB8Image] {
    cutSpread(picture, spread).map(\.page)
}

/// As `cutSpreadPages`, with each page also as it is before the paint: the picture's straight strip
/// that holds it. A page's own edges are read from that (`pageOfSpread`), so that the gutter, which
/// is not an edge of the paper, is not read as one.
func cutSpread(_ picture: RGB8Image, _ spread: SpreadReport) -> [(page: RGB8Image, strip: RGB8Image)] {
    guard spread.split, spread.gutter.count == 2 else { return [] }
    let alongX = spread.axis == "x"
    guard (alongX ? picture.width : picture.height) == spread.extent, spread.extent >= 2 else { return [] }
    let span = alongX ? picture.height : picture.width
    let g0 = spread.gutter[0], g1 = spread.gutter[1]
    /// The gutter's place along the axis at row (column) `i`.
    func gutter(_ i: Int) -> Double { g0 + (g1 - g0) * (Double(i) + 0.5) / Double(span) }
    /// A page's outer edge at each row (column), whole pixels: `side` where the page has none of its own.
    func outer(_ page: Int, side: Int) -> [Int] {
        guard let edges = spread.pageEdges, edges.count == 2, let at = edges[page]?.at, at.count >= 2 else {
            return [Int](repeating: side, count: span)
        }
        return (0..<span).map { i in
            let p = (Double(i) + 0.5) / Double(span) * Double(at.count - 1), k = min(at.count - 2, Int(p))
            return max(0, min(spread.extent, Int((at[k] + (at[k + 1] - at[k]) * (p - Double(k))).rounded())))
        }
    }
    let low = max(1, min(spread.extent - 1, Int(min(g0, g1).rounded(.down))))
    let high = max(low, min(spread.extent - 1, Int(max(g0, g1).rounded(.up))))
    let firstOuter = outer(0, side: 0), secondOuter = outer(1, side: spread.extent)
    // Each page's strip: from the outermost place of its outer edge to the innermost of the gutter.
    let start = min(low - 1, firstOuter.min() ?? 0), end = max(high + 1, secondOuter.max() ?? spread.extent)
    let firstStrip = alongX ? picture.cropped(x: start, y: 0, width: high - start, height: picture.height)
                            : picture.cropped(x: 0, y: start, width: picture.width, height: high - start)
    let secondStrip = alongX ? picture.cropped(x: low, y: 0, width: end - low, height: picture.height)
                             : picture.cropped(x: 0, y: low, width: picture.width, height: end - low)
    var first = firstStrip, second = secondStrip
    let paint = borderPaint(picture) ?? 0xFFFFFF
    let colour = (UInt8(paint >> 16 & 0xFF), UInt8(paint >> 8 & 0xFF), UInt8(paint & 0xFF))
    for i in 0..<span {
        // A pixel belongs to the page its middle lies in.
        let g = max(low, min(high, Int(gutter(i).rounded())))
        func blank(_ page: inout RGB8Image, _ range: Range<Int>, from: Int) {
            for a in range { alongX ? page.setPixel(a - from, i, colour) : page.setPixel(i, a - from, colour) }
        }
        blank(&first, g..<high, from: start)
        blank(&first, start..<max(start, min(high, firstOuter[i])), from: start)
        blank(&second, low..<g, from: low)
        blank(&second, min(end, max(low, secondOuter[i]))..<end, from: low)
    }
    return [(first, firstStrip), (second, secondStrip)]
}

extension FlattenSummary {
    /// The numbers of one page cut from this spread (`page` 0 or 1, as `cutSpreadPages` orders them),
    /// whose picture is `image`: the capture's own numbers, with the picture's size, the mark's
    /// evidence that is read from the picture (`edgePaint`, from `strip` when given: the page before
    /// the paint at its gutter), and no outline in the photo, which is the spread's. The page's mark is
    /// then made from the capture and from its own picture.
    public func pageOfSpread(_ page: Int, image: RGB8Image, strip: RGB8Image? = nil) -> FlattenSummary {
        var s = self
        let alongX = spread?.axis != "y"
        let whole = Double(max(1, alongX ? widthPixels : heightPixels))
        let share = Double(alongX ? image.width : image.height) / whole
        func r1(_ v: Double) -> Double { (v * 10).rounded() / 10 }
        s.widthPixels = image.width; s.heightPixels = image.height
        if alongX { s.widthMM = r1(widthMM * share); s.pageWidthMM = pageWidthMM.map { r1($0 * share) } }
        else { s.heightMM = r1(heightMM * share); s.pageHeightMM = pageHeightMM.map { r1($0 * share) } }
        s.plainWidthPixels = nil; s.plainHeightPixels = nil
        s.pageCorners = nil; s.pageOutline = nil
        s.paperSize = nil; s.paperShape = nil; s.paperShapeMM = nil; s.scaledToPaper = nil
        s.edgePaint = FlattenKit.edgePaint(strip ?? image)
        s.castShadow = castShadow.flatMap { $0.pages.indices.contains(page) ? CastShadowReport(pages: [$0.pages[page]]) : nil }
        s.spread = nil
        s.spreadPage = page + 1
        return s
    }
}
