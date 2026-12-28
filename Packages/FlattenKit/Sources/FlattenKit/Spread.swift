import Foundation

// An open book in the flattened picture: is the picture a spread of two pages, and where is
// its gutter (docs/STAGES.md, "Books as pages").
//
// The model. A spread is two pages of one height that meet along a gutter. The gutter runs
// across the picture's short side, near its middle. Along it the paper lies in a valley, the
// picture shows one line from the paper's head to its tail, and the print of both pages runs
// towards it and stops short at an inner margin. A photo, a box or a rule printed on a page ends
// before the paper does. A sheet that was folded in two differs by its print: it runs across the
// fold, or along it.
//
// The frame is that of the outline judge (OutlineJudge.swift): candidates, the same evidence of
// each, one score, and the picture is a spread if a score reaches `SpreadLimits.splitScore`. Where the
// paper of one page curls over the gutter two lines do: the page's edge and the end of the shade it casts on the
// other page. Both say that a gutter is there; the sharper one says where (`lineSharp`).
// The candidates are the strongest lines that run from the picture's head to its tail, followed the
// way the outer edge of a page is (PageOfBook.swift). Nothing here knows any book or test sheet.
// The flattened picture is never changed: the pages are cut from it.

/// Settled numbers of the spread model. Lengths in millimetres of paper.
enum SpreadLimits {
    /// The picture is read at about this many pixels a millimetre (print needs no more to be traced).
    static let readPixelsPerMM = 4.0
    /// The gutter is looked for within this share of the long side, either way from its middle.
    static let gutterOffMiddleShare = 0.15
    /// The head and tail of the picture are left out by this share: the gutter runs out there.
    static let endSkipShare = 0.08
    /// The valley is read in this many bands from head to tail.
    static let bands = 12
    /// The paper at a gutter lies this far or more under the paper to both sides, mm (the judge's `gutterValleyDeepMM`).
    static let valleyDeepMM = 3.0
    /// The paper to either side is read between these distances from the line, mm (the judge's `gutterShoulderMM`).
    static let shoulderMM = 20.0...40.0
    /// The valley's bottom is looked for this far either side of a line, mm: depth places a gutter no closer.
    static let valleyReachMM = 8.0
    /// This many lines from head to tail are weighed, strongest first.
    static let linesFollowed = 4
    /// A step in brightness of this many levels (of 255) across a line is a full step.
    static let lineFullLevels = 60.0
    /// The inner margins: print that ends this far from the line is a full margin on its side, mm.
    static let marginFullMM = 8.0
    /// A side's margin is read from the ends of this many lines of print or more; fewer do not say.
    static let marginLines = 3
    /// A line of print belongs to a page's side of the gutter when it ends within this of the line, mm.
    static let printNearMM = 45.0
    /// A line of print crosses the gutter when it runs this far past it on both sides, mm.
    static let printCrossMM = 4.0
    /// This many lines of print on a side are a full page of print.
    static let printFullLines = 6.0
    /// This many lines across the gutter are print that runs across it in full.
    static let crossFullLines = 3.0
    /// The weights of the terms of `SpreadEvidence`, and the score the first candidate needs for the picture to be split. Fitted
    /// together on the dev scans: on a spread the lines within the mark's tolerance are to outscore the other lines and the threshold, on
    /// any other page the threshold is to outscore every line. Results, and with each document left out in turn: docs/STAGES.md.
    /// `printCrosses` is not fitted: no crease of a dev spread has print across it, and one other dev page has. It is set so that a sheet
    /// with print across its fold is left whole however deep the fold is and however strong its line.
    static let weights: [String: Double] = [
        "valley": 5.4, "line": 6.05, "lineEnds": 6.45, "margin": 3.45,
        "printBoth": 2.0, "printCrosses": -9.5, "printAlong": -4.5,
    ]
    static let splitScore = 10.75
    /// A step in the light is sharp when this share of it lies between two neighbouring columns of the picture as it is read (a quarter
    /// of a millimetre). An edge of paper is; the end of the shade beside it is spread over a millimetre or more. Measured on the dev spreads.
    static let sharpShare = 0.3
    /// The step's own light is read this far to either side of it, mm.
    static let sharpReachMM = 2.0
    /// What a sharp line counts for, against `score`, when two or more lines reach `splitScore` and the place of the gutter is asked for.
    /// The middle of the range (11 to 25) in which the dev spreads keep their lines on both the nets of 0.54 and of 0.55.
    static let sharpWeight = 15.0
    /// How far a gutter wanders from its straight line without meaning it, one sigma, mm: up to this the marks on the dev
    /// spreads lie as near the straight line as the crease read band by band; where it bends by 1.5 mm and more they lie
    /// 0.3 mm from the crease and 2.3 mm from the line. The cut takes that share of the bend which is not wander.
    static let wanderSigmaMM = 1.0
    /// The bend is read as the middle of this many bands to either side.
    static let bendBands = 2
}

/// What was measured of one candidate gutter line. Each term is 0 to 1.
public struct SpreadEvidence: Codable, Equatable {
    /// Share of the bands in which the paper at the line lies in a valley of the heights.
    public var valley = 0.0
    /// The valley's depth, mm (median over the bands; 0 with no depth).
    public var valleyMM = 0.0
    /// The picture's own line along the candidate: the step in brightness across it, as a share of a full step, the mean from head to tail.
    public var line = 0.0
    /// The same over the last stretch at the head or at the tail, whichever is less: what is printed on a page stops short there.
    public var lineEnds = 0.0
    /// How sharp the step across the line is, as a share of `sharpShare` (the median of the bands): an edge of paper is sharp, the end of
    /// its shade is not. It tells where the gutter is, not whether there is one, so it is no part of `score`.
    public var lineSharp = 0.0
    /// The inner margins: how far each page's print ends from the line, as a share of `marginFullMM`,
    /// the two sides counting half each. A side with too little print to say counts nothing.
    public var margin = 0.0
    /// Lines of print that end short of the line, on the side with fewer, as a share of a full page.
    public var printBoth = 0.0
    /// Lines of print that run across the line, as a share of `crossFullLines`.
    public var printCrosses = 0.0
    /// Share of the picture's print (by length) that runs along the line and not towards it.
    public var printAlong = 0.0

    public var terms: [(name: String, value: Double)] {
        [("valley", valley), ("line", line), ("lineEnds", lineEnds), ("margin", margin),
         ("printBoth", printBoth), ("printCrosses", printCrosses), ("printAlong", printAlong)]
    }

    public var score: Double {
        terms.reduce(0) { $0 + (SpreadLimits.weights[$1.name] ?? 0) * $1.value }
    }
}

extension SpreadEvidence {
    /// A scan saved before 0.48 has no `lineEnds`, and its `line` was measured another way; its cut is kept as it was saved.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value(_ key: CodingKeys) throws -> Double { try c.decodeIfPresent(Double.self, forKey: key) ?? 0 }
        valley = try value(.valley); valleyMM = try value(.valleyMM)
        line = try value(.line); lineEnds = try value(.lineEnds); lineSharp = try value(.lineSharp)
        margin = try value(.margin)
        printBoth = try value(.printBoth); printCrosses = try value(.printCrosses); printAlong = try value(.printAlong)
    }
}

/// One candidate gutter: a straight line from the picture's head to its tail.
public struct GutterCandidate: Codable, Equatable {
    /// What put it forward: "line", a line of the picture from head to tail. (Scans saved before 0.48 name others.)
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
    /// How far the gutter lies from the straight line between those two, pixels along the axis, at evenly spaced places from the
    /// first row (column) to the last: the crease of a book is straight, but in the picture it may come out bent. Nil in scans saved
    /// before 0.55, whose cut is straight.
    public var bend: [Double]? = nil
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
        r.bend = bend.map { axis == "x" ? $0.reversed() : $0.map { -$0 } }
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

    /// Where the gutter lies along the axis, pixels, at this share (0 to 1) of the way from the first row (column) to the last.
    public func gutter(at share: Double) -> Double {
        let straight = gutter[0] + (gutter[1] - gutter[0]) * share
        guard let bend, bend.count >= 2 else { return straight }
        let p = min(1, max(0, share)) * Double(bend.count - 1), k = min(bend.count - 2, Int(p))
        return straight + bend[k] + (bend[k + 1] - bend[k]) * (p - Double(k))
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
    /// The light of the photo, as it was before the light on the page was evened.
    var lum: [Double]
    /// Where the picture is painted outside its page.
    var paint: [Bool]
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

/// Looks for the gutter of a spread in a flattened picture. Nil for a picture too small to say, or with no line at all.
/// `photoLight`: how bright the photo is at a place of the picture (pixels), over a square of so many pixels, before the light on
/// the page was evened. The line of a gutter is a step in the light: one page ends there, and the other lies in its shade.
/// Evening the light takes such steps away, so they are not to be read afterwards. Nil: the picture's light is the photo's own.
func findSpread(_ picture: RGB8Image, mmPerPixel: Double, heights: HeightGrid?,
                photoLight: ((_ x: Double, _ y: Double, _ over: Int) -> Double)? = nil) -> SpreadReport? {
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
    // The columns the gutter is looked for in, and those read beside them.
    let xa = Int((0.5 - L.gutterOffMiddleShare) * Double(w)), xb = Int((0.5 + L.gutterOffMiddleShare) * Double(w))
    typealias Follow = PageOfBookLimits
    let apart = max(1, Int((Follow.lineApartMM * ppm).rounded()))
    let columns = max(0, xa - 2 * apart)..<min(w, xb + 2 * apart + 1)
    var lum = LightMap(small).lum
    if let photoLight {
        for y in 0..<h { for x in columns {
            let px = (Double(x) + 0.5) * Double(f) - 0.5, py = (Double(y) + 0.5) * Double(f) - 0.5
            lum[y * w + x] = transposed ? photoLight(py, px, f) : photoLight(px, py, f)
        } }
    }
    var paint = [Bool](repeating: false, count: w * h)
    if let colour = borderPaint(picture) {
        for y in 0..<h { for x in columns {
            let a = x * f + f / 2, b = y * f + f / 2
            let i = (transposed ? a * picture.width + b : b * picture.width + a) * 3
            paint[y * w + x] = UInt32(picture.pixels[i]) << 16 | UInt32(picture.pixels[i + 1]) << 8 | UInt32(picture.pixels[i + 2]) == colour
        } }
    }
    // Paper of the paint's own colour (burnt out, say) cannot be told from paint: then nothing is taken for paint.
    let middle = (h / 4)..<(h - h / 4)
    let like = middle.reduce(0) { n, y in n + columns.reduce(0) { $0 + (paint[y * w + $1] ? 1 : 0) } }
    if Double(like) >= paperLikePaintShare * Double(middle.count * columns.count) { paint = [Bool](repeating: false, count: w * h) }
    let view = SpreadView(w: w, h: h, lum: lum, paint: paint,
                          ink: inkMap(small, mmPerPixel: mm, darkShare: LineScoreLimits.darkShare),
                          ppm: ppm, factor: Double(f), transposed: transposed, heights: heights)

    // The bands, head to tail.
    let y0 = Int(L.endSkipShare * Double(h)), y1 = h - y0
    let nb = L.bands
    let bandRows = (0..<nb).map { (y0 + (y1 - y0) * $0 / nb)..<(y0 + (y1 - y0) * ($0 + 1) / nb) }
    let bandMid = bandRows.map { 0.5 * Double($0.lowerBound + $0.upperBound) }

    // The paper's height in each band and column.
    var height = [[Double?]](repeating: [Double?](repeating: nil, count: w), count: nb)
    if heights != nil {
        for b in 0..<nb {
            let rows = bandRows[b]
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

    // The picture's lines from head to tail, strongest first: each with its place in every band, and the straight line through those.
    let lineBands = max(8, Int(Double(h) * mm / Follow.bandMM))
    let reach = max(1, Int((Follow.stepMM * ppm).rounded()))
    let seen = paperStepsSeen(view.lum, w: w, h: h, bands: lineBands, reach: reach, columns: columns, paint: view.paint)
    let step = seen.map { row in row.map { min(abs($0 ?? 0), L.lineFullLevels) } }
    let lines = strongestWays(step, columns: xa..<(xb + 1), count: L.linesFollowed, wander: max(1, Int((Follow.wanderPerBandMM * ppm).rounded())),
                              wanderCost: Follow.wanderCostLevels, apart: apart)
    // A line is told by the paper to either side of it, which places it only as well as that paper is wide. Its place in a band is
    // where the brightness changes the most from one column to the next, near enough to be the same line.
    let sharp = paperSteps(view.lum, w: w, h: h, bands: lineBands, reach: 1, columns: columns).map { row in row.map { abs($0) } }
    func place(_ line: [Int], band b: Int) -> Double {
        let near = max(0, line[b] - apart)...min(w - 1, line[b] + apart)
        let most = near.map { sharp[b][$0] }.max() ?? 0
        let there = near.filter { sharp[b][$0] == most }
        return Double(there.reduce(0, +)) / Double(max(1, there.count))
    }
    /// How much of the step at a line's place in a band lies between two neighbouring columns; nil where paint is near.
    func sharpness(_ line: [Int], band b: Int) -> Double? {
        let r = max(2, Int((L.sharpReachMM * ppm).rounded())), x = Int(place(line, band: b).rounded())
        guard x - r >= 0, x + r < w else { return nil }
        let rows = (h * b / lineBands)..<(h * (b + 1) / lineBands)
        var profile: [Double] = []
        for c in (x - r)...(x + r) {
            let paper = rows.filter { !view.paint[$0 * w + c] }
            guard 2 * paper.count >= rows.count, !paper.isEmpty else { return nil }
            profile.append(median(paper.map { view.lum[$0 * w + c] }))
        }
        let whole = abs(median(Array(profile[0..<(r - 1)])) - median(Array(profile[(r + 2)...])))
        // Half the step over two columns is that over one. Under `heldLevels` a step says nothing of its shape.
        return 0.5 * abs(profile[r + 1] - profile[r - 1]) / max(whole, Follow.heldLevels)
    }

    /// The straight line x = a·y + b (view pixels) through a line's places, by least squares.
    func straight(_ line: [Int]) -> (a: Double, b: Double) {
        let ys = line.indices.map { (Double($0) + 0.5) * Double(h) / Double(lineBands) }
        let xs = line.indices.map { place(line, band: $0) }
        let my = ys.reduce(0, +) / Double(lineBands), mx = xs.reduce(0, +) / Double(lineBands)
        var syy = 0.0, syx = 0.0
        for (y, x) in zip(ys, xs) { syy += (y - my) * (y - my); syx += (y - my) * (x - mx) }
        let a = syx / syy
        return (a, mx - a * my)
    }

    /// How far a line's own places lie from the straight line through them, view pixels, from head to tail: the crease as the cut follows
    /// it (`gutterBend`). A band where the line cannot be read lies between its neighbours.
    func bend(_ line: [Int], a: Double, b: Double) -> [Double] {
        gutterBend(line.indices.map { i in
            guard seen[i][line[i]] != nil else { return nil }
            return place(line, band: i) - a * (Double(i) + 0.5) * Double(h) / Double(lineBands) - b
        }, wanderSigma: L.wanderSigmaMM * ppm)
    }

    /// The evidence of a line of the picture, and of the straight line x = a·y + b through it, where the cut would be.
    func measure(_ line: [Int], a: Double, b: Double) -> SpreadEvidence {
        var e = SpreadEvidence()
        // Where the page stops short of the picture's head or tail there is paint and no line to be seen: the line is asked for over the paper.
        let onPaper = line.indices.filter { seen[$0][line[$0]] != nil }
        let steps = onPaper.map { step[$0][line[$0]] / L.lineFullLevels }
        let end = max(1, min(steps.count / 2, Int((Follow.endMM / Follow.bandMM).rounded())))
        e.line = steps.reduce(0, +) / Double(max(1, steps.count))
        e.lineEnds = min(steps.prefix(end).reduce(0, +), steps.suffix(end).reduce(0, +)) / Double(end)
        let shares = onPaper.compactMap { sharpness(line, band: $0) }
        e.lineSharp = shares.isEmpty ? 0 : min(1, median(shares) / L.sharpShare)
        // The valley's bottom near the line.
        var deep = 0, depths: [Double] = []
        let valleyReach = Int((L.valleyReachMM * ppm).rounded())
        for i in 0..<nb {
            let x = Int((a * bandMid[i] + b).rounded())
            let near = stride(from: -valleyReach, through: valleyReach, by: 2).compactMap { valleyAt(i, x + $0) }
            guard let v = near.max() else { continue }
            depths.append(v)
            if v >= L.valleyDeepMM { deep += 1 }
        }
        e.valley = Double(deep) / Double(nb)
        e.valleyMM = depths.isEmpty ? 0 : (median(depths) * 10).rounded() / 10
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
        func r3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
        e.valley = r3(e.valley); e.line = r3(e.line); e.lineEnds = r3(e.lineEnds); e.lineSharp = r3(e.lineSharp); e.margin = r3(e.margin)
        e.printBoth = r3(e.printBoth); e.printCrosses = r3(e.printCrosses); e.printAlong = r3(e.printAlong)
        return e
    }

    let extent = transposed ? picture.height : picture.width
    let span = Double(transposed ? picture.width : picture.height)
    var bends: [[Double]] = []
    var candidates: [GutterCandidate] = lines.map { line in
        let p = straight(line)
        bends.append(bend(line, a: p.a, b: p.b).map { ($0 * Double(f) * 10).rounded() / 10 })
        let e = measure(line, a: p.a, b: p.b)
        // Back to picture pixels: where the line meets the first and last row.
        let start = (p.b + 0.5) * Double(f), end = (p.a * (span / Double(f)) + p.b + 0.5) * Double(f)
        return GutterCandidate(source: "line", start: (start * 10).rounded() / 10, end: (end * 10).rounded() / 10,
                               evidence: e, score: (e.score * 1000).rounded() / 1000)
    }
    // Best first; a tie goes to the stronger line. Of the lines that are a gutter's, the one that best says where it is.
    func rank(_ c: GutterCandidate) -> Double { c.score >= L.splitScore ? c.score + L.sharpWeight * c.evidence.lineSharp : c.score }
    let order = candidates.enumerated().sorted {
        let a = $0.element, b = $1.element
        if (a.score >= L.splitScore) != (b.score >= L.splitScore) { return a.score >= L.splitScore }
        return rank(a) != rank(b) ? rank(a) > rank(b) : $0.offset < $1.offset
    }
    candidates = order.map(\.element)
    guard let first = candidates.first else { return nil }
    let split = first.score >= L.splitScore
    let why = split
        ? String(format: "a gutter at %.0f%% of the picture: score %.2f", 100 * (first.start + first.end) / 2 / Double(extent), first.score)
        : String(format: "no gutter: the best line scores %.2f, under %.2f", first.score, L.splitScore)
    return SpreadReport(split: split, axis: transposed ? "y" : "x", extent: extent, gutter: [first.start, first.end], bend: bends[order[0].offset],
                        score: first.score, source: first.source, evidence: first.evidence, why: why, candidates: candidates)
}

/// How far a gutter is taken to lie from its straight line, from head to tail (evenly spaced, the ends included), when it is seen to lie
/// `seen` off it in each of evenly spaced bands (nil: not seen). A bend of about `wanderSigma` is as likely the reading's as the crease's,
/// and counts half; a larger one counts nearly whole. No bands enough to say: straight.
func gutterBend(_ seen: [Double?], wanderSigma: Double) -> [Double] {
    let n = seen.count, near = SpreadLimits.bendBands
    let known = seen.indices.filter { seen[$0] != nil }
    guard n >= 2, 2 * known.count >= n, known.count > 2 * near else { return [0, 0] }
    // A single band that took print for the crease goes; then the curve is smoothed.
    var steady = [Double](repeating: 0, count: n)
    for i in known { steady[i] = median(known.filter { abs($0 - i) <= near }.map { seen[$0]! }) }
    for i in seen.indices where seen[i] == nil {
        let before = known.last { $0 < i }, after = known.first { $0 > i }
        if let p = before, let q = after { steady[i] = steady[p] + (steady[q] - steady[p]) * Double(i - p) / Double(q - p) }
        else { steady[i] = steady[before ?? after!] }
    }
    let smooth = steady.indices.map { 0.25 * steady[max(0, $0 - 1)] + 0.5 * steady[$0] + 0.25 * steady[min(n - 1, $0 + 1)] }
    let most = smooth.map { abs($0) }.max() ?? 0
    let share = most * most / (most * most + wanderSigma * wanderSigma)
    // From the bands' middles to places with the ends included.
    return (0..<n).map { i in
        let p = min(Double(n - 1), max(0, Double(i) / Double(n - 1) * Double(n) - 0.5)), k = min(n - 2, Int(p))
        return share * (smooth[k] + (smooth[k + 1] - smooth[k]) * (p - Double(k)))
    }
}

/// One page cut from a spread: its picture, and the numbers of that picture.
public struct SpreadPage {
    public var image: RGB8Image
    public var summary: FlattenSummary
}

/// The two pages of a spread, cut from its picture at the gutter: first the one on the low side of the
/// axis (the left page of a picture the right way up; the top one when the gutter runs across). Each
/// page is the picture from its outer edge, where one was found (`pageEdges`), or else from the picture's
/// border, up to the gutter; where that leans or bends, what lies past it is painted the colour the picture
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
    /// The gutter's place along the axis at each row (column).
    let gutter = (0..<span).map { spread.gutter(at: (Double($0) + 0.5) / Double(span)) }
    let least = gutter.min() ?? 0, most = gutter.max() ?? 0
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
    let low = max(1, min(spread.extent - 1, Int(least.rounded(.down))))
    let high = max(low, min(spread.extent - 1, Int(most.rounded(.up))))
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
        let g = max(low, min(high, Int(gutter[i].rounded())))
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
        s.pageBeyond = nil          // what lies beyond the whole book's outline is no matter of one page
        s.castShadow = castShadow.flatMap { $0.pages.indices.contains(page) ? CastShadowReport(pages: [$0.pages[page]]) : nil }
        let mm = s.widthMM / Double(max(1, s.widthPixels))
        s.edgePaint = FlattenKit.edgePaint(strip ?? image, mmPerPixel: edgePaint?.steps == nil || mm <= 0 ? nil : mm)
        if paperTone != nil, mm > 0 {
            s.paperTone = PaperToneReport(sides: paperAtSides(image, mmPerPixel: mm, gutter: gutterSide(page: page, alongX: alongX)).map { ($0 * 1000).rounded() / 1000 },
                                          dark: darkPaper(image, mmPerPixel: mm).map { ($0 * 1000).rounded() / 1000 })
        }
        s.spread = nil
        s.spreadPage = page + 1
        return s
    }
}
