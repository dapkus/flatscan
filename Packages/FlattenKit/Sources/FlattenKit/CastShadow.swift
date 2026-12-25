import Foundation

// A shadow cast across an open book, in the finished picture (docs/STAGES.md, section 7).
//
// A book has shade of its own: the page dips to the gutter and falls away at its outer edge. That shade
// runs along the gutter, so the light at one distance from the gutter is the same from the head of the
// page to its foot. The shadow of a hand or a phone is not like that: going along the gutter one crosses its
// edge, and the light changes within a few millimetres. So each place is compared with the middle level at its own distance
// from the gutter, and what is counted is how much of the page's bare paper lies at such an edge.
//
// Only bare paper is read. Print is closed over, pictures and tinted boxes are left out (their
// edges are sharp, or they are far darker than the page), and of a page that is mostly pictures nothing is said.

/// How much of each page of a spread lies at the edge of a cast shadow.
public struct CastShadowReport: Codable, Equatable {
    /// For each page, in the order of the pages: the share of its bare paper where the light changes by
    /// more than `CastShadow.change` over `CastShadow.overMM` along the gutter. Nil for a page with too little bare paper to say.
    public var pages: [Double?]

    public init(pages: [Double?]) { self.pages = pages }

    /// The worse page's share; nil when nothing can be said of any page.
    public var share: Double? { pages.compactMap { $0 }.max() }
}

/// The measure's own numbers. `EvidenceLimits.castShadowShare` is the limit that marks a page.
enum CastShadow {
    /// The picture is read in square cells this wide, mm.
    static let cellMM = 2.0
    /// The paper's level in a cell: this share of its pixels is darker (print falls below).
    static let paperLevelShare = 0.85
    /// The gutter's own dip, left out on either side of it, mm.
    static let gutterMM = 10.0
    /// The page's rim, left out along its other three sides, mm.
    static let rimMM = 10.0
    /// Cells this much darker than their page's bright paper (as a share of it) are a picture, not paper in shade.
    static let pictureBelow = 0.75
    /// A step this large between two neighbouring cells (natural log of the level) is a printed edge: a shadow's is softer.
    static let printedStep = 0.08
    /// The light must change by more than this (natural log of the level, so 3 %)...
    static let change = 0.03
    /// ...over this distance along the gutter, in cells, mm = cells x `cellMM`.
    static let overCells = 3
    /// With less than this share of a page left as bare paper nothing is said of it.
    static let leastPaper = 0.5
    /// A page of fewer cells than this is too small to read.
    static let leastCells = 100
}

/// A grid of numbers with a mark for the cells that hold one. Rows run along the gutter.
private struct ShadeGrid {
    let rows: Int, columns: Int
    var value: [Double]

    subscript(r: Int, c: Int) -> Double { value[r * columns + c] }

    /// Every cell takes the largest (or smallest) of itself and its eight neighbours.
    func spread(largest: Bool) -> ShadeGrid {
        var out = self
        for r in 0..<rows { for c in 0..<columns {
            var best = self[r, c]
            for y in max(0, r - 1)...min(rows - 1, r + 1) { for x in max(0, c - 1)...min(columns - 1, c + 1) {
                let v = self[y, x]
                if largest ? v > best : v < best { best = v }
            } }
            out.value[r * columns + c] = best
        } }
        return out
    }
}

/// The paper's level in each cell of the picture, its rows along the gutter.
private func paperLevels(_ image: RGB8Image, cell: Double, alongX: Bool) -> ShadeGrid {
    let across = Int(Double(image.width) / cell), down = Int(Double(image.height) / cell)
    var levels = [Double](repeating: 0, count: across * down)
    image.pixels.withUnsafeBufferPointer { p in
        var counts = [Int](repeating: 0, count: 256)
        for j in 0..<down { for i in 0..<across {
            for k in 0..<256 { counts[k] = 0 }
            var n = 0
            let y0 = Int((Double(j) * cell).rounded()), y1 = Int((Double(j + 1) * cell).rounded())
            let x0 = Int((Double(i) * cell).rounded()), x1 = Int((Double(i + 1) * cell).rounded())
            for y in y0..<min(y1, image.height) {
                for x in x0..<min(x1, image.width) {
                    let at = (y * image.width + x) * 3
                    let red = Int(p[at]) * 299, green = Int(p[at + 1]) * 587, blue = Int(p[at + 2]) * 114
                    counts[(red + green + blue) / 1000] += 1
                    n += 1
                }
            }
            let want = Int(CastShadow.paperLevelShare * Double(n))
            var seen = 0, level = 0
            while level < 255 {
                seen += counts[level]
                if seen > want { break }
                level += 1
            }
            levels[j * across + i] = Double(max(1, level))
        } }
    }
    if alongX { return ShadeGrid(rows: down, columns: across, value: levels) }
    var turned = [Double](repeating: 0, count: levels.count)
    for j in 0..<down { for i in 0..<across { turned[i * down + j] = levels[j * across + i] } }
    return ShadeGrid(rows: across, columns: down, value: turned)
}

/// Reads `CastShadowReport` from the finished picture of a spread. Nil for a picture that is not cut in two at a
/// gutter: without one the page's own shade has no known direction.
func castShadow(_ image: RGB8Image, mmPerPixel: Double, spread: SpreadReport) -> CastShadowReport? {
    guard spread.split, spread.gutter.count == 2, mmPerPixel > 0 else { return nil }
    let cell = CastShadow.cellMM / mmPerPixel
    guard cell >= 2 else { return nil }
    // Print goes: a dark cell between bright ones takes their level.
    let paper = paperLevels(image, cell: cell, alongX: spread.axis != "y").spread(largest: true).spread(largest: false)
    let rows = paper.rows, columns = paper.columns
    guard rows > CastShadow.overCells, columns > 2 else { return nil }
    var light = paper
    for i in light.value.indices { light.value[i] = Maths.log(paper.value[i]) }

    /// The cells within two of a marked one, marked too.
    func widened(_ marks: [Bool]) -> [Bool] {
        var out = marks
        for r in 0..<rows { for c in 0..<columns where marks[r * columns + c] {
            for y in max(0, r - 2)...min(rows - 1, r + 2) { for x in max(0, c - 2)...min(columns - 1, c + 2) {
                out[y * columns + x] = true
            } }
        } }
        return out
    }
    var steps = [Bool](repeating: false, count: rows * columns)
    for r in 0..<rows { for c in 0..<columns {
        let here = r * columns + c
        if r > 0, abs(light[r, c] - light[r - 1, c]) > CastShadow.printedStep { steps[here] = true; steps[here - columns] = true }
        if c > 0, abs(light[r, c] - light[r, c - 1]) > CastShadow.printedStep { steps[here] = true; steps[here - 1] = true }
    } }
    let printed = widened(steps)

    // The gutter and the pages' outer edges, in cells, at the middle of a row.
    func gutter(_ row: Int) -> Double {
        let share = (Double(row) + 0.5) / Double(rows)
        return (spread.gutter[0] + (spread.gutter[1] - spread.gutter[0]) * share) / cell
    }
    func outer(_ page: Int, _ row: Int) -> Double {
        let none = page == 0 ? 0 : Double(columns)
        guard let edges = spread.pageEdges, page < edges.count, let at = edges[page]?.at, at.count > 1 else { return none }
        let place = (Double(row) + 0.5) / Double(rows) * Double(at.count - 1)
        let i = min(at.count - 2, Int(place))
        return (at[i] + (at[i + 1] - at[i]) * (place - Double(i))) / cell
    }
    let rim = CastShadow.rimMM / CastShadow.cellMM, dip = CastShadow.gutterMM / CastShadow.cellMM

    func share(_ page: Int) -> Double? {
        var inside = [Bool](repeating: false, count: rows * columns)
        var levels: [Double] = []
        for r in 0..<rows where Double(r) + 0.5 > rim && Double(r) + 0.5 < Double(rows) - rim {
            let g = gutter(r), o = outer(page, r)
            let low = page == 0 ? o + rim : g + dip, high = page == 0 ? g - dip : o - rim
            for c in 0..<columns where Double(c) + 0.5 > low && Double(c) + 0.5 < high {
                inside[r * columns + c] = true
                levels.append(paper[r, c])
            }
        }
        guard levels.count >= CastShadow.leastCells else { return nil }
        let bright = levels.sorted()[levels.count * 3 / 4]
        let pictures = widened(paper.value.map { $0 < CastShadow.pictureBelow * bright })
        var bare = inside
        var left = 0
        for i in bare.indices where bare[i] {
            if pictures[i] || printed[i] { bare[i] = false } else { left += 1 }
        }
        guard Double(left) >= CastShadow.leastPaper * Double(levels.count) else { return nil }
        // The page's own shade: the middle level at each distance from the gutter. It goes.
        var rest = [Double](repeating: 0, count: rows * columns)
        for c in 0..<columns {
            let column = (0..<rows).filter { bare[$0 * columns + c] }
            guard !column.isEmpty else { continue }
            let own = median(column.map { light[$0, c] })
            for r in column { rest[r * columns + c] = light[r, c] - own }
        }
        // The mean of each cell and its bare neighbours, against the paper's grain.
        var smooth = rest
        for r in 0..<rows { for c in 0..<columns where bare[r * columns + c] {
            var sum = 0.0, n = 0.0
            for y in max(0, r - 1)...min(rows - 1, r + 1) { for x in max(0, c - 1)...min(columns - 1, c + 1) where bare[y * columns + x] {
                sum += rest[y * columns + x]; n += 1
            } }
            smooth[r * columns + c] = sum / n
        } }
        var compared = 0, atAnEdge = 0
        let far = CastShadow.overCells * columns
        for i in 0..<(rows * columns - far) where bare[i] && bare[i + far] {
            compared += 1
            if abs(smooth[i + far] - smooth[i]) > CastShadow.change { atAnEdge += 1 }
        }
        guard compared >= CastShadow.leastCells else { return nil }
        return (Double(atAnEdge) / Double(compared) * 10000).rounded() / 10000
    }
    let pages = [share(0), share(1)]
    return pages.contains { $0 != nil } ? CastShadowReport(pages: pages) : nil
}
