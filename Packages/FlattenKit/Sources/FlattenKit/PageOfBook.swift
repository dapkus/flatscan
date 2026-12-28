import Foundation

// The outer edge of each page of an open book (docs/STAGES.md, "The outer edge of a page").
//
// The model. The outline of an open book is the whole book as it lies: beyond the page that faces the
// camera it shows the page block (the stacked edges of the leaves beneath) and often the cover. The edge
// of the facing page is a line from the page's head to its tail, near its outer side, with one paper
// inside it. Beyond it lie more such lines, the leaves' own edges, and the cover's; none lies inside it.
// So the page's edge is the innermost of the lines that are as good as the best. What else can look like
// one is told by the print and by the page's ends: a column has lines of print starting at it, a rule on
// the page has print crossing it or just beyond it, and a box or a photo stops short of the head or tail.
//
// The page's edge also has the page's paper just inside it. The strongest line can lie on the cover, whose
// own edge or gloss is a clear step; there the colour inside it is the cover's, and a line further in that
// has paper inside it takes its place. A picture printed to the page's rim has no paper inside it either, but
// then there is no such line further in.
//
// The frame is that of the spread model (Spread.swift): candidates, the same evidence of each, one score.
// Where no candidate reaches `cutScore` the page is left as wide as the outline has it: a page block left
// on a page is an ugly margin, a cut inside the page loses what is printed there.

/// Settled numbers of the page's outer edge. Lengths in millimetres of paper.
enum PageOfBookLimits {
    /// The picture is read at about this many pixels a millimetre.
    static let readPixelsPerMM = 4.0
    /// The edge is looked for within this share of the page's width from its outer side.
    static let reachShare = 0.3
    /// The page is read in bands this high from head to tail. Of each band the middle brightness along
    /// it is taken at each column, so that rows of print, which cover less than half a band, do not count.
    static let bandMM = 5.0
    /// The step in brightness across a line is read over this much to either side of it, mm.
    static let stepMM = 0.75
    /// A line may move sideways by this much from one band to the next, mm: the flattened edge of a page
    /// that curls is not quite straight.
    static let wanderPerBandMM = 1.0
    /// What a line loses, in levels, for each pixel it moves: of two ways as strong the straighter.
    static let wanderCostLevels = 0.15
    /// A step of this many levels (of 255) is a full step.
    static let fullStepLevels = 12.0
    /// A band holds the line when its step there is this many levels or more, and the way the line's is.
    static let heldLevels = 1.5
    /// The head and the tail of the page, where a box or a picture printed on it stops short, mm.
    static let endMM = 20.0
    /// This many lines are followed on each page, strongest first, and none nearer than this to another.
    static let linesFollowed = 8
    static let lineApartMM = 1.5
    /// A line of print starts at the candidate when it ends within this of it, inside, mm.
    static let printStartsMM = 3.0
    /// Print this near the candidate, outside, is the page's own: a page block has none.
    static let printBeyondMM = 10.0
    /// The page block and cover of a thick book show this much beyond the page, mm.
    static let deepBlockMM = 60.0
    /// Nearer than this to the outline's side a line is the outline's own side, mm. The outline's side is where the
    /// paint beyond it ends, not the picture's border: the two part where the side is ragged or runs at a slant.
    static let outlineSideMM = 3.0
    /// A page is cut at a line that scores this or more: on the dev set no line inside a page did.
    static let cutScore = 4.45
    /// A line further in is as good as the best when it scores no less than this under it.
    static let asGoodAsBest = 1.5
    /// The cut lies this far inside the line, so that the line's own shadow goes with what is beyond, mm.
    static let insideLineMM = 0.4
    /// The colour just inside a line is read over this much, mm.
    static let insideMM = 3.0
    /// The page's body ends this share of its width from its outer side, short of the gutter's shade.
    static let pageBodyShare = 0.8
    /// The page's paper is the colour of this share of the page beyond the reach of the lines, the lightest.
    static let paperShare = 0.25
    /// Inside a line lies paper when the colour there is no further than this from the page's paper
    /// (`PageEdgeEvidence.offPaper`). On the dev set the limit can stand anywhere from 0.05 to 0.26.
    static let paperColour = 0.12
    /// This many lines of print are print in full.
    static let printFullLines = 3.0
}

/// What each term adds to the score of a candidate edge. Fitted (logistic) on both outer sides of the 60
/// spreads of the dev set, each document left out in turn, against edges marked by eye: docs/STAGES.md.
enum PageEdgeWeight {
    static let held = 3.05
    static let ends = 2.85
    static let step = 2.4
    static let far = -3.5
    static let printStarts = -2.25
    static let printBeyond = -3.6
}

/// What was measured of one candidate edge. Each term is 0 to 1.
public struct PageEdgeEvidence: Codable, Equatable {
    /// Share of the bands, head to tail, that hold the line.
    public var held = 0.0
    /// Share of the bands with any step there at the head and at the tail (`endMM` each), whichever is less.
    public var ends = 0.0
    /// The step in brightness across it, as a share of a full step.
    public var step = 0.0
    /// How far in from the outline's side it lies, as a share of the deepest page block.
    public var far = 0.0
    /// Lines of print that start at the line, as a share of print in full.
    public var printStarts = 0.0
    /// Lines of print that cross the line or lie just beyond it, as a share of print in full.
    public var printBeyond = 0.0
    /// How far the colour just inside the line is from the page's paper: the most any of red, green and blue
    /// differs, each as a share of the mean of the three, so that shade does not count. Not part of the score.
    public var offPaper: Double?

    var score: Double {
        typealias W = PageEdgeWeight
        return W.held * held + W.ends * ends + W.step * step + W.far * far + W.printStarts * printStarts + W.printBeyond * printBeyond
    }
}

/// The outer edge of one page of a spread.
public struct PageOuterEdge: Codable, Equatable {
    /// Where the edge is, in pixels along the spread's axis from the picture's edge, at places evenly
    /// spaced from the picture's first row (column) to its last, both ends included.
    public var at: [Double]
    public var evidence: PageEdgeEvidence
    public var score: Double
}

/// The outer edge of each page of a split spread, or nil where the page is left as wide as the outline has it.
func findPageEdges(_ picture: RGB8Image, mmPerPixel: Double, spread: SpreadReport) -> [PageOuterEdge?] {
    pageEdgeCandidates(picture, mmPerPixel: mmPerPixel, spread: spread).map(choosePageEdge)
}

/// Of one page's candidates, given from the outer side inwards: the innermost of those as good as the best.
func choosePageEdge(_ candidates: [PageOuterEdge]) -> PageOuterEdge? {
    typealias L = PageOfBookLimits
    func innermost(_ some: [PageOuterEdge]) -> Int? {
        guard let best = some.map(\.score).max(), best >= L.cutScore else { return nil }
        return some.lastIndex { $0.score >= max(L.cutScore, best - L.asGoodAsBest) }
    }
    func hasPaper(_ e: PageOuterEdge) -> Bool { (e.evidence.offPaper ?? 0) <= L.paperColour }
    guard let first = innermost(candidates) else { return nil }
    if hasPaper(candidates[first]) { return candidates[first] }
    // Something else than the page's paper lies inside it: the cover, if there is such paper further in.
    let further = candidates[(first + 1)...].filter(hasPaper)
    return innermost(further).map { further[$0] } ?? candidates[first]
}

/// The picture near one page's outer side: small, grey, the side at column 0 and the page's head at row 0.
private struct SideView {
    var w: Int, h: Int
    var lum: [Double]
    /// Where the outline's side is at each row: the first column that is not paint.
    var side: [Double]
    /// The picture's red, green and blue.
    var rgb: [Double]
    /// The colour of the page's paper.
    var paper: [Double]
    /// The lines of print: where each starts and ends across the page, and how far down it is.
    var print: [(x0: Double, x1: Double, y: Double)]
}

/// Every candidate outer edge of both pages of a split spread, each page's from its outer side inwards.
func pageEdgeCandidates(_ picture: RGB8Image, mmPerPixel: Double, spread: SpreadReport) -> [[PageOuterEdge]] {
    typealias L = PageOfBookLimits
    guard spread.split, spread.gutter.count == 2 else { return [[], []] }
    let f = max(1, Int((1 / mmPerPixel / L.readPixelsPerMM).rounded(.down)))
    let small = boxDownsample(picture, factor: f)
    let mm = mmPerPixel * Double(f), ppm = 1 / mm
    let lum = LightMap(small).lum
    let alongX = spread.axis == "x"
    let extent = alongX ? small.width : small.height, span = alongX ? small.height : small.width
    let print = tracePrint(small, mmPerPixel: mm, alongX: alongX, options: LineScoreOptions()).compactMap { l -> (x0: Double, x1: Double, y: Double)? in
        guard let a = l.along.first, let b = l.along.last, !l.across.isEmpty else { return nil }
        return (a * ppm, b * ppm, median(l.across) * ppm)
    }
    let paint = borderPaint(picture)
    /// How far the paint reaches in from the outer side, at a row of the small picture, in its columns.
    func paintDepth(_ page: Int, row y: Int, within w: Int) -> Double {
        guard let paint else { return 0 }
        let row = min(span * f - 1, y * f + f / 2)
        var a = 0
        while a < w * f {
            let across = page == 0 ? a : spread.extent - 1 - a
            let i = (alongX ? row * picture.width + across : across * picture.width + row) * 3
            let c = UInt32(picture.pixels[i]) << 16 | UInt32(picture.pixels[i + 1]) << 8 | UInt32(picture.pixels[i + 2])
            if c != paint { break }
            a += 1
        }
        return Double(a) / Double(f)
    }
    let middle = (spread.gutter[0] + spread.gutter[1]) / 2 / Double(f)
    return [0, 1].map { page -> [PageOuterEdge] in
        let pageWidth = page == 0 ? middle : Double(extent) - middle
        let reach = Int(L.reachShare * pageWidth)
        let w = min(Int(pageWidth), reach + Int(2 * L.stepMM * ppm) + 2)
        guard reach > Int(4 * L.stepMM * ppm), Double(span) * mm > 8 * L.bandMM else { return [] }
        var view = SideView(w: w, h: span, lum: [Double](repeating: 0, count: w * span),
                            side: (0..<span).map { paintDepth(page, row: $0, within: w) },
                            rgb: [Double](repeating: 0, count: w * span * 3), paper: [], print: [])
        for y in 0..<span { for x in 0..<w {
            let a = page == 0 ? x : extent - 1 - x
            let i = alongX ? y * small.width + a : a * small.width + y
            view.lum[y * w + x] = lum[i]
            for c in 0..<3 { view.rgb[(y * w + x) * 3 + c] = Double(small.pixels[i * 3 + c]) }
        } }
        // The page's paper: the lightest part of the page beyond the lines' reach, short of the gutter's shade.
        var body: [[Double]] = []
        for y in stride(from: span / 10, to: span - span / 10, by: 2) { for x in stride(from: reach, to: Int(L.pageBodyShare * pageWidth), by: 2) {
            let a = page == 0 ? x : extent - 1 - x
            let i = (alongX ? y * small.width + a : a * small.width + y) * 3
            body.append((0..<3).map { Double(small.pixels[i + $0]) })
        } }
        let light = body.map { $0[0] + $0[1] + $0[2] }.sorted()
        if !light.isEmpty {
            let least = light[min(light.count - 1, Int((1 - L.paperShare) * Double(light.count)))]
            let paper = body.filter { $0[0] + $0[1] + $0[2] >= least }
            view.paper = (0..<3).map { c in median(paper.map { $0[c] }) }
        }
        view.print = page == 0 ? print : print.map { (Double(extent - 1) - $0.x1, Double(extent - 1) - $0.x0, $0.y) }
        let inside = L.insideLineMM * ppm
        return candidates(view, mm: mm, reach: reach).map { c in
            // Back to picture pixels: the bands' places carried to evenly spaced ones with the ends included.
            var edge = c
            edge.at = c.at.map { x in
                let a = (x + 0.5 + inside) * Double(f)
                return ((page == 0 ? a : Double(spread.extent) - a) * 10).rounded() / 10
            }
            return edge
        }
    }
}

/// The step in the paper's brightness across each column of a picture, in each of `bands` equal bands from head to tail:
/// the mean of the `reach` columns after it less that of the `reach` before. Of each band the middle brightness along it is taken,
/// so that rows of print, which cover less than half a band, do not count. 0 outside `columns` and within `reach` of their ends.
func paperSteps(_ lum: [Double], w: Int, h: Int, bands: Int, reach: Int, columns: Range<Int>) -> [[Double]] {
    paperStepsSeen(lum, w: w, h: h, bands: bands, reach: reach, columns: columns, paint: nil).map { row in row.map { $0 ?? 0 } }
}

/// The same, with nil where the picture says nothing: where more than half a band of a column that is read is `paint`
/// (what the picture is painted outside its page). A band's middle brightness is that of its paper.
func paperStepsSeen(_ lum: [Double], w: Int, h: Int, bands: Int, reach k: Int, columns: Range<Int>, paint: [Bool]?) -> [[Double?]] {
    var step = [[Double?]](repeating: [Double?](repeating: 0, count: w), count: bands)
    guard columns.count > 2 * k else { return step }
    for b in 0..<bands {
        let rows = (h * b / bands)..<(h * (b + 1) / bands)
        var profile = [Double](repeating: 0, count: w)
        var column = [Double](repeating: 0, count: rows.count)
        var blank = [Bool](repeating: false, count: w)
        for x in columns {
            for (i, y) in rows.enumerated() { column[i] = lum[y * w + x] }
            if let paint {
                let paper = rows.filter { !paint[$0 * w + x] }
                if 2 * paper.count < rows.count { blank[x] = true; continue }
                if paper.count < rows.count { profile[x] = median(paper.map { lum[$0 * w + x] }); continue }
            }
            profile[x] = median(column)
        }
        for x in (columns.lowerBound + k)..<(columns.upperBound - k) {
            if paint != nil, blank[(x - k)...(x + k)].contains(true) { step[b][x] = nil; continue }
            var after = 0.0, before = 0.0
            for d in 1...k { after += profile[x + d]; before += profile[x - d] }
            step[b][x] = (after - before) / Double(k)
        }
    }
    return step
}

/// The ways from head to tail with the most step in brightness under them, strongest first: for each band the column
/// it passes. `step`: the size of the step at each column of each band. A way moves by `wander` columns at most from one band to
/// the next and loses `wanderCost` for each; it keeps to `columns`, and lies more than `apart` columns from those before it.
func strongestWays(_ step: [[Double]], columns: Range<Int>, count: Int, wander: Int, wanderCost: Double, apart: Int) -> [[Int]] {
    let bands = step.count, low = columns.lowerBound, n = columns.count
    guard bands > 0, n > 0 else { return [] }
    var left = step.map { Array($0[columns]) }
    var ways: [[Int]] = []
    for _ in 0..<count {
        var best = left[0]
        var from = [[Int]](repeating: [Int](repeating: 0, count: n), count: bands)
        for b in 1..<bands {
            var next = [Double](repeating: 0, count: n)
            for x in 0..<n {
                var top = -Double.infinity
                for d in -wander...wander where x + d >= 0 && x + d < n {
                    let s = best[x + d] - wanderCost * Double(abs(d))
                    if s > top || (s == top && abs(d) < abs(from[b][x] - x)) { top = s; from[b][x] = x + d }
                }
                next[x] = top + left[b][x]
            }
            best = next
        }
        guard let last = (0..<n).max(by: { best[$0] < best[$1] }), best[last] > 0 else { break }
        var way = [Int](repeating: last, count: bands)
        for b in stride(from: bands - 1, to: 0, by: -1) { way[b - 1] = from[b][way[b]] }
        ways.append(way.map { $0 + low })
        for b in 0..<bands { for x in max(0, way[b] - apart)...min(n - 1, way[b] + apart) { left[b][x] = 0 } }
    }
    return ways
}

/// The candidates of one side, from the outer side inwards; `at` in the view's columns.
private func candidates(_ v: SideView, mm: Double, reach: Int) -> [PageOuterEdge] {
    typealias L = PageOfBookLimits
    let ppm = 1 / mm, w = v.w
    let bands = max(8, Int(Double(v.h) * mm / L.bandMM))
    let k = max(1, Int((L.stepMM * ppm).rounded()))
    // The step inwards across each column, band by band: positive where the inside is the lighter.
    let step = paperSteps(v.lum, w: w, h: v.h, bands: bands, reach: k, columns: 0..<w)
    let size = step.map { row in row.map { min(abs($0), L.fullStepLevels) } }
    let lines = strongestWays(size, columns: 0..<reach, count: L.linesFollowed, wander: max(1, Int((L.wanderPerBandMM * ppm).rounded())),
                              wanderCost: L.wanderCostLevels, apart: max(1, Int((L.lineApartMM * ppm).rounded())))
    // The outline's own side is no candidate: beyond it there is no paper to cut off.
    let side = (0..<bands).map { b in median(Array(v.side[(v.h * b / bands)..<(v.h * (b + 1) / bands)])) }
    let edges = lines.filter { line in
        median(line.indices.map { Double(line[$0]) - side[$0] }) * mm >= L.outlineSideMM
    }.map { line -> PageOuterEdge in
        let steps = line.indices.map { step[$0][line[$0]] }
        let way = median(steps) < 0 ? -1.0 : 1.0
        var e = PageEdgeEvidence()
        let holds = steps.map { $0 * way >= L.heldLevels ? 1.0 : 0.0 }
        e.held = holds.reduce(0, +) / Double(bands)
        let end = max(1, min(bands / 2, Int((L.endMM / L.bandMM).rounded())))
        // Either way: a picture that runs to the page's foot may be darker than what lies beyond it.
        let any = steps.map { abs($0) >= L.heldLevels ? 1.0 : 0.0 }
        e.ends = min(any.prefix(end).reduce(0, +), any.suffix(end).reduce(0, +)) / Double(end)
        e.far = min(1, median(line.map(Double.init)) * mm / L.deepBlockMM)
        e.step = min(1, median(steps.map { abs($0) }) / L.fullStepLevels)
        var starts = 0, beyond = 0
        for s in v.print {
            let g = Double(line[max(0, min(bands - 1, Int(s.y / Double(v.h) * Double(bands))))])
            if s.x0 >= g - 1 * ppm, s.x0 <= g + L.printStartsMM * ppm { starts += 1 }
            else if s.x0 < g, s.x1 >= g - L.printBeyondMM * ppm { beyond += 1 }
        }
        e.printStarts = min(1, Double(starts) / L.printFullLines)
        e.printBeyond = min(1, Double(beyond) / L.printFullLines)
        if !v.paper.isEmpty {
            let within = max(1, Int(L.insideMM * ppm))
            e.offPaper = (median((0..<bands).map { b -> Double in
                let cols = min(w - 1, line[b] + k)..<max(min(w, line[b] + k + within), min(w, line[b] + k + 1))
                let rows = (v.h * b / bands)..<(v.h * (b + 1) / bands)
                let here = (0..<3).map { c in median(rows.flatMap { y in cols.map { v.rgb[(y * w + $0) * 3 + c] } }) }
                return hueApart(here, v.paper)
            }) * 1000).rounded() / 1000
        }
        // From the middles of the bands to places with both ends included: as many, the two ends held.
        let n = bands
        let at = (0...n).map { i -> Double in
            let a = line[max(0, i - 1)], b = line[min(n - 1, i)]
            return Double(a + b) / 2
        }
        return PageOuterEdge(at: at, evidence: e, score: (e.score * 1000).rounded() / 1000)
    }
    return edges.sorted { median($0.at) < median($1.at) }
}
