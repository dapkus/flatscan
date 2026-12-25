import Foundation

// The last of the table inside the trimmed edge (the end of the rim's cleaning, Trim.swift).
//
// `cleanRim` reads one line of pixels at a time and knows one table colour a side. Where the
// edge was not found (the page's shadow, a book's cover, a glare on the table) it stops
// short at some lines and not at others, and stripes and specks of table stay. Here the same
// question is asked of areas, with the colours seen outside the page at that very place:
//
//   1. What lies outside the trimmed edge within a centimetre gives the colours of the
//      surroundings there; what lies well inside gives the paper's.
//   2. From the outside inwards, cells of those colours are followed as long as they hang
//      together, and then the edge's own blur, part table and part paper.
//   3. A piece goes only where even, bare paper lies just past it. A photograph or a
//      coloured panel that runs to the page's edge has none there, and stays.
//
// Print stays by three more tests. A side that does not lie on one plain surface is left
// alone. Past the blur's reach nothing is taken where the picture steps from one thing to
// another at the trimmed edge: the page begins there. And what has no colour (a shadow, but
// a black bar too) must run along the edge, not into the page.
//
// And blank paper stays by three. A piece must be table beside the paper right behind it, not
// only beside the brightest paper near by; the edge it leaves must be even, as paper's is; and
// it may not end in a notch cut out of a shaded strip.

enum EdgeScrapLimits {
    // MARK: Sensor facts
    /// Surroundings and paper differ by this at least in some channel (levels), or a shadow on
    /// the paper would pass for table. As for the rim (`cleanRim`).
    static let apart: Float = Float(2 * TrimLimits.minContrast)
    /// The surroundings are darker than this share of the paper.
    static let darkerThanPaper: Float = 0.9
    /// Under this much colour (largest less smallest channel) table cannot be told from grey print.
    static let coloured: Float = 25
    /// Bare paper is even: its brightness spreads by no more than this share of itself (deviation).
    /// Beside scraps on the dev scans it spreads 0.004 to 0.03, in photographs mostly 0.03 to 0.09.
    static let evenSpread: Float = 0.03
    /// Bare paper is at least this bright beside the paper's colour read near by, at most this
    /// much brighter, and its channels' shares of the light are the paper's within this.
    static let paperLight: ClosedRange<Float> = 0.75...1.35
    static let paperTint: Float = 0.03
    /// A place whose brightest paper is under this share of the page's has no paper to go by.
    static let paperOfPage = 0.6
    // MARK: Weights
    /// Colours seen on this share of the surroundings near by are theirs.
    static let seenShare = 0.01
    /// This share of what lies just past a piece must be bare paper.
    static let bareShare = 0.98
    /// How deep a colourless piece may go, meters, and how many times its depth it must run along.
    static let greyReach = 0.004
    static let greyRun: Float = 3
    /// The edge's blur between table and paper, at most, meters: an edge that stands off the
    /// page's plane, and the shadow it throws, blur over 2 mm on the dev scans.
    static let blur = 0.002
    /// In the blur the table's share only falls on the way in, but for this much of noise.
    /// Where it rises again there is something on the paper.
    static let blurRise: Float = 0.1
    /// The bare paper is looked for from this far past a piece to this far, meters, and
    /// this far to either side.
    static let pastFrom = 0.001
    static let pastReach = 0.004
    static let pastAlong = 0.003
    /// Where the surroundings and the paper of a place are read, meters.
    static let near = 0.010
    static let paperFrom = 0.003, paperTo = 0.020
    /// The largest piece of the surroundings' colour that goes because it stands alone, square meters.
    static let loosePiece = 4e-6
    /// The edge that is left strays from its own course (the mean over `edgeStep` to either
    /// side) by at most this on the mean over `edgeWindow`, meters, or by this share of the
    /// depth that is taken.
    static let edgeFray = 0.0001
    static let frayShare: Float = 0.1
    static let edgeStep = 0.001
    static let edgeWindow = 0.004
    /// What stays beside a piece is of its kind and shows a notch of this depth, meters, when its
    /// light is this share of the paper's: too light for most tables, too dark for bare paper.
    static let notch = 0.0005
    static let shaded: ClosedRange<Float> = 0.5...0.9
    // MARK: Method
    /// The cell the picture is read in (rounded up to whole pixels), and the square that shares one reading of the
    /// surroundings, meters.
    static let cell = 0.000165
    static let tile = 0.005
}

/// The picture's cells near the trimmed edge: how far inside it each lies (cells, negative
/// outside; infinite further in than `far`), of which side, and its mean colour.
private struct EdgeCells {
    let inset: [Float], sideOf: [UInt8], r: [Float], g: [Float], b: [Float], offPhoto: [Bool]
    /// The stretches of each row that lie near an edge.
    let spans: [(Range<Int>, Range<Int>)]

    init(_ before: RGB8Image, w: Int, h: Int, cell: Int, sides: [TrimSide], curves: [[Double]], far: Float, farOut: Float,
         background: (UInt8, UInt8, UInt8)?) {
        let n = w * h
        var inset = [Float](repeating: .infinity, count: n), sideOf = [UInt8](repeating: 0, count: n)
        var r = [Float](repeating: 0, count: n), g = r, b = r
        var offPhoto = [Bool](repeating: false, count: n)
        var spans = [(Range<Int>, Range<Int>)](repeating: (0..<w, w..<w), count: h)
        // One line of numbers for all sides: read for every cell.
        let lines = sides.map { (ax: $0.a.x, ay: $0.a.y, nx: $0.n.x, ny: $0.n.y, dx: $0.d.x / $0.spacing, dy: $0.d.y / $0.spacing) }
        let starts = curves.indices.map { curves[..<$0].reduce(0) { $0 + $1.count } }, lasts = curves.map { $0.count - 1 }
        let curve = curves.flatMap { $0 }
        func reading(_ x: Int, _ y: Int) -> (Float, Int) {
            let fx = (Double(x) + 0.5) * Double(cell) - 0.5, fy = (Double(y) + 0.5) * Double(cell) - 0.5
            var least = Double.infinity, which = 0
            for k in 0..<lines.count {
                let s = lines[k], rx = fx - s.ax, ry = fy - s.ay
                let at = rx * s.dx + ry * s.dy
                let i = max(0, min(lasts[k] - 1, Int(max(0, at)))), f = max(0, min(1, at - Double(i)))
                let e = curve[starts[k] + i] * (1 - f) + curve[starts[k] + i + 1] * f - rx * s.nx - ry * s.ny
                if e < least { least = e; which = k }
            }
            return (Float(least / Double(cell)), which)
        }
        before.pixels.withUnsafeBufferPointer { px in
            inset.withUnsafeMutableBufferPointer { inset in
            sideOf.withUnsafeMutableBufferPointer { sideOf in
            r.withUnsafeMutableBufferPointer { r in
            g.withUnsafeMutableBufferPointer { g in
            b.withUnsafeMutableBufferPointer { b in
            offPhoto.withUnsafeMutableBufferPointer { offPhoto in
            spans.withUnsafeMutableBufferPointer { spans in
                concurrentBands(h) { rows in
                    for y in rows {
                        var x = 0, first = w, last = -1, inside = 0
                        while x < w {
                            let (d, which) = reading(x, y)
                            guard d < far else {
                                // Well inside: the edge is at least that much further on.
                                let skip = max(1, min(w - x, Int((d - far) / 2)))
                                first = min(first, x); last = x + skip - 1; inside += skip
                                x += skip
                                continue
                            }
                            let q = y * w + x
                            inset[q] = d; sideOf[q] = UInt8(which)
                            // Further out nothing is read.
                            guard d >= -farOut else { x += 1; continue }
                            var sr = 0, sg = 0, sb = 0, blank = false
                            for yy in (y * cell)..<((y + 1) * cell) {
                                for xx in (x * cell)..<((x + 1) * cell) {
                                    let i = (yy * before.width + xx) * 3
                                    sr += Int(px[i]); sg += Int(px[i + 1]); sb += Int(px[i + 2])
                                    if let c = background, px[i] == c.0, px[i + 1] == c.1, px[i + 2] == c.2 { blank = true }
                                }
                            }
                            let m = Float(cell * cell)
                            r[q] = Float(sr) / m; g[q] = Float(sg) / m; b[q] = Float(sb) / m
                            offPhoto[q] = blank
                            x += 1
                        }
                        if inside > 0, inside == last - first + 1 { spans[y] = (0..<first, (last + 1)..<w) }
                    }
                }
            } } } } } } }
        }
        self.inset = inset; self.sideOf = sideOf; self.r = r; self.g = g; self.b = b; self.offPhoto = offPhoto; self.spans = spans
    }
}

/// Gives the paper's colour to what is still table inside the trimmed edge. `before` is the
/// picture as it was before `cleanRim`, and `rim` are the pixels that painted: a scrap often
/// lies behind them and hangs together with the outside only through them. Returns the offsets
/// of the pixels painted here.
func clearEdgeScraps(_ image: inout RGB8Image, before: RGB8Image, trim: PageTrim, rim: [Int],
                     background: (UInt8, UInt8, UInt8)?,
                     reachIn: Double, pixelsPerMeter ppm: Double) -> [Int] {
    typealias L = EdgeScrapLimits
    let cell = max(1, Int((L.cell * ppm).rounded(.up)))
    let w = image.width / cell, h = image.height / cell, per = ppm / Double(cell)
    let sides = trim.sides.filter { $0.offsets.count >= 8 && ($0.n.x != 0 || $0.n.y != 0) }
    guard sides.count == 4, w > 32, h > 32, reachIn > 0,
          sides.contains(where: { $0.plainShare >= TrimLimits.minPlainShare }) else { return [] }
    let n = w * h
    func cells(_ meters: Double) -> Float { Float(meters * per) }

    let far = cells(L.paperTo)
    let curves = sides.map { s in (0..<s.offsets.count).map { s.offset(at: Double($0) * s.spacing) } }
    let farOut = cells(L.near + 2 * L.tile)
    let near = EdgeCells(before, w: w, h: h, cell: cell, sides: sides, curves: curves, far: far, farOut: farOut, background: background)
    let inset = near.inset, sideOf = near.sideOf, r = near.r, g = near.g, b = near.b, offPhoto = near.offPhoto
    let spans = near.spans
    /// Every cell near the edge, row by row.
    func eachNear(_ visit: (Int) -> Void) {
        for y in 0..<h { for x in spans[y].0 { visit(y * w + x) }; for x in spans[y].1 { visit(y * w + x) } }
    }
    // Cells the rim's cleaning painted whole (a pixel can be listed twice).
    var cleanedCells = [Bool](repeating: false, count: n)
    var paintedOf = [UInt8](repeating: 0, count: n)
    var listed = [Bool](repeating: false, count: image.width * image.height)
    for i in rim where !listed[i / 3] {
        listed[i / 3] = true
        let p = i / 3, x = (p % image.width) / cell, y = (p / image.width) / cell
        if x < w, y < h { paintedOf[y * w + x] += 1 }
    }
    eachNear { if Int(paintedOf[$0]) == cell * cell, inset[$0] > 0 { cleanedCells[$0] = true } }
    let cleaned = cleanedCells

    // The page's brightness and its paper's tint, where it is well inside.
    var well: [(light: Float, at: Int)] = []
    let wellFrom = cells(0.005)
    for q in stride(from: 0, to: n, by: 31) where inset[q] < far && inset[q] > wellFrom {
        let light: Float = r[q] + g[q] + b[q]
        well.append((light, q))
    }
    well.sort { $0.light < $1.light }
    guard well.count >= 50 else { return [] }
    let pageLight = Double(well[well.count * 3 / 4].light)
    var tint = (Float(0), Float(0), Float(0))
    for (_, q) in well[(well.count * 3 / 4)...] { tint.0 += r[q]; tint.1 += g[q]; tint.2 += b[q] }
    let tintSum = max(1, tint.0 + tint.1 + tint.2)
    tint = (tint.0 / tintSum, tint.1 / tintSum, tint.2 / tintSum)

    let soft = cells(L.blur)
    // Per tile: the paper's colour, and which cells have the colour of the surroundings
    // (further out than the blur reaches it makes no difference).
    let reach = cells(reachIn), tile = max(4, Int(L.tile * per)), look = Int(L.near * per)
    let across = (w + tile - 1) / tile, down = (h + tile - 1) / tile
    var papers = [(Float, Float, Float)?](repeating: nil, count: across * down)
    var likes = [Bool](repeating: false, count: n)
    func bin(_ q: Int) -> (Int, Int, Int) { (Int(r[q]) >> 4, Int(g[q]) >> 4, Int(b[q]) >> 4) }
    func unlike(_ q: Int, _ p: (Float, Float, Float)) -> Bool {
        max(abs(r[q] - p.0), abs(g[q] - p.1), abs(b[q] - p.2)) >= L.apart
            && r[q] + g[q] + b[q] < L.darkerThanPaper * (p.0 + p.1 + p.2)
    }
    papers.withUnsafeMutableBufferPointer { paper in
        likes.withUnsafeMutableBufferPointer { like in
            concurrentBands(down, minBand: 1) { rows in
                var light = [Int](repeating: 0, count: 768)
                var seen = [Int](repeating: 0, count: 4096)
                for ty in rows {
                    for tx in 0..<across {
                        let ys = (ty * tile)..<min(h, (ty + 1) * tile), xs = (tx * tile)..<min(w, (tx + 1) * tile)
                        guard ys.contains(where: { y in xs.contains { inset[y * w + $0] <= reach && inset[y * w + $0] >= -soft } }) else { continue }
                        let ry = max(0, ys.lowerBound - look)..<min(h, ys.upperBound + look)
                        let rx = max(0, xs.lowerBound - look)..<min(w, xs.upperBound + look)
                        for i in 0..<768 { light[i] = 0 }
                        var within = 0
                        let from = cells(L.paperFrom)
                        for y in stride(from: ry.lowerBound, to: ry.upperBound, by: 2) { for x in stride(from: rx.lowerBound, to: rx.upperBound, by: 2) {
                            let q = y * w + x
                            if inset[q] > from, inset[q] < far, !cleaned[q] { light[min(767, Int(r[q] + g[q] + b[q]))] += 1; within += 1 }
                        } }
                        guard within >= 12 else { continue }
                        // (Every other cell of every other row is enough for the paper.)
                        // The paper: the mean of the brightest fifth and what is nearly as bright.
                        var top = 767, above = 0
                        while top > 0, above + light[top] < within / 5 { above += light[top]; top -= 1 }
                        guard Double(top) >= L.paperOfPage * pageLight else { continue }
                        var sum = (Float(0), Float(0), Float(0)), m: Float = 0
                        for y in stride(from: ry.lowerBound, to: ry.upperBound, by: 2) { for x in stride(from: rx.lowerBound, to: rx.upperBound, by: 2) {
                            let q = y * w + x
                            if inset[q] > from, inset[q] < far, !cleaned[q], r[q] + g[q] + b[q] >= 0.92 * Float(top) {
                                sum.0 += r[q]; sum.1 += g[q]; sum.2 += b[q]; m += 1
                            }
                        } }
                        let p = (sum.0 / m, sum.1 / m, sum.2 / m)
                        // A picture's bright part is not the page's paper.
                        let whole = p.0 + p.1 + p.2
                        guard max(abs(p.0 / whole - tint.0), abs(p.1 / whole - tint.1), abs(p.2 / whole - tint.2)) <= L.paperTint else { continue }
                        paper[ty * across + tx] = p
                        for i in 0..<4096 { seen[i] = 0 }
                        var outside = 0
                        let clear = -cells(0.0005)
                        for y in ry { for x in rx {
                            let q = y * w + x
                            guard inset[q] < clear, inset[q] >= -farOut, !offPhoto[q] else { continue }
                            outside += 1
                            if unlike(q, p) { let c = bin(q); seen[c.0 << 8 | c.1 << 4 | c.2] += 1 }
                        } }
                        guard outside >= 50 else { continue }
                        let enough = max(1, Int((L.seenShare * Double(outside)).rounded(.up)))
                        // The colour's own bin or one beside it.
                        func isSeen(_ c: (Int, Int, Int)) -> Bool {
                            let i = c.0 << 8 | c.1 << 4 | c.2
                            return seen[i] >= enough
                                || c.0 > 0 && seen[i - 256] >= enough || c.0 < 15 && seen[i + 256] >= enough
                                || c.1 > 0 && seen[i - 16] >= enough || c.1 < 15 && seen[i + 16] >= enough
                                || c.2 > 0 && seen[i - 1] >= enough || c.2 < 15 && seen[i + 1] >= enough
                        }
                        for y in ys { for x in xs {
                            let q = y * w + x
                            if inset[q] <= reach, inset[q] >= -soft, !offPhoto[q], unlike(q, p), isSeen(bin(q)) { like[q] = true }
                        } }
                    }
                }
            }
        }
    }
    let paper = papers, like = likes
    func paperAt(_ q: Int) -> (Float, Float, Float)? { paper[(q / w) / tile * across + (q % w) / tile] }
    func around(_ q: Int, _ visit: (Int) -> Void) {
        let x = q % w
        if x > 0 { visit(q - 1) }
        if x < w - 1 { visit(q + 1) }
        if q >= w { visit(q - w) }
        if q < n - w { visit(q + w) }
    }

    // From the outside inwards.
    var core = [Bool](repeating: false, count: n)
    var queue: [Int] = []
    eachNear { if like[$0], inset[$0] <= 0 { core[$0] = true; queue.append($0) } }
    var head = 0
    while head < queue.count {
        let q = queue[head]; head += 1
        around(q) { if like[$0], !core[$0] { core[$0] = true; queue.append($0) } }
    }
    // Where the picture steps from one thing to another at the trimmed edge, per station.
    let steps: [[Bool]] = zip(sides, curves).map { s, curve in
        curve.indices.map { j in
            func mean(_ a: Double, _ c: Double) -> (Float, Float, Float)? {
                var t = (Float(0), Float(0), Float(0))
                for v in [a, c] {
                    let u = Double(j) * s.spacing, vv = curve[j] + v * ppm
                    let x = Int((s.a.x + s.d.x * u + s.n.x * vv) / Double(cell)), y = Int((s.a.y + s.d.y * u + s.n.y * vv) / Double(cell))
                    guard x >= 0, y >= 0, x < w, y < h else { return nil }
                    t.0 += r[y * w + x] / 2; t.1 += g[y * w + x] / 2; t.2 += b[y * w + x] / 2
                }
                return t
            }
            guard let o = mean(0.00075, 0.00125), let i = mean(-0.00075, -0.00125) else { return true }
            return max(abs(o.0 - i.0), abs(o.1 - i.1), abs(o.2 - i.2)) >= Float(TrimLimits.minContrast)
        }
    }
    // How far each run of found or cleaned cells goes along the side it belongs to.
    func alongRun(_ q: Int, most: Float) -> Bool {
        let step = abs(sides[Int(sideOf[q])].n.y) > 0.7 ? 1 : w
        let place = step == 1 ? q % w : q / w, last = step == 1 ? w - 1 : h - 1
        var run = 1, i = q, p = place
        while p > 0, Float(run) < most, inset[i - step] > 0, core[i - step] || cleaned[i - step] { i -= step; p -= 1; run += 1 }
        i = q; p = place
        while p < last, Float(run) < most, inset[i + step] > 0, core[i + step] || cleaned[i + step] { i += step; p += 1; run += 1 }
        return Float(run) >= most
    }
    let shallow = cells(TrimLimits.rimReachGrey), greyDeep = cells(L.greyReach)
    let taken = queue.filter { q in
        guard sides[Int(sideOf[q])].plainShare >= TrimLimits.minPlainShare else { return false }
        if inset[q] <= shallow { return true }
        let s = sides[Int(sideOf[q])]
        let fx = Double((q % w) * cell) - s.a.x, fy = Double((q / w) * cell) - s.a.y
        let j = Int(((fx * s.d.x + fy * s.d.y) / s.spacing).rounded())
        if steps[Int(sideOf[q])][max(0, min(steps[Int(sideOf[q])].count - 1, j))] { return false }
        if max(r[q], g[q], b[q]) - min(r[q], g[q], b[q]) >= L.coloured { return true }
        return inset[q] <= greyDeep && alongRun(q, most: L.greyRun * inset[q])
    }
    guard !taken.isEmpty else { return [] }
    // The edge's blur: on the line from the paper's colour to that of the nearest cell taken.
    var piece = [Bool](repeating: false, count: n), source = [Int32](repeating: -1, count: n)
    var share = [Float](repeating: 1, count: n)
    queue = taken
    for q in taken { piece[q] = true; source[q] = Int32(q) }
    head = 0
    while head < queue.count {
        let q = queue[head]; head += 1
        let s = Int(source[q]), sx = s % w, sy = s / w
        around(q) { c in
            // What has the table's full colour and was not taken above is no blur.
            guard !piece[c], !(like[c] && inset[c] > shallow), inset[c] < far, !offPhoto[c],
                  sides[Int(sideOf[c])].plainShare >= TrimLimits.minPlainShare, let p = paperAt(c) else { return }
            let dx = Float(c % w - sx), dy = Float(c / w - sy)
            guard dx * dx + dy * dy <= soft * soft else { return }
            let ax = (r[s] - p.0, g[s] - p.1, b[s] - p.2), e = (r[c] - p.0, g[c] - p.1, b[c] - p.2)
            let f = (e.0 * ax.0 + e.1 * ax.1 + e.2 * ax.2) / (ax.0 * ax.0 + ax.1 * ax.1 + ax.2 * ax.2 + 1)
            guard f >= Float(TrimLimits.rimShare), f <= share[q] + L.blurRise,
                  max(abs(e.0 - f * ax.0), abs(e.1 - f * ax.1), abs(e.2 - f * ax.2)) <= Float(TrimLimits.tableTolerance) else { return }
            piece[c] = true; source[c] = Int32(s); share[c] = min(share[q], f); queue.append(c)
        }
    }
    let found = queue.filter { inset[$0] > 0 && !cleaned[$0] }
    guard !found.isEmpty else { return [] }

    // How far past the pieces, the outside and the rim each cell lies (two passes, steps of 1 and √2).
    let past = cells(L.pastReach), pastFrom = cells(L.pastFrom)
    var distance = [Float](repeating: .infinity, count: n)
    eachNear { if inset[$0] <= 0 || cleaned[$0] || piece[$0] { distance[$0] = 0 } }
    distance.withUnsafeMutableBufferPointer { d in
        let diagonal = Float(2).squareRoot()
        for y in 1..<h { for span in [spans[y].0, spans[y].1] { for x in span where x > 0 && x < w - 1 {
            let q = y * w + x
            d[q] = min(d[q], d[q - 1] + 1, d[q - w] + 1, min(d[q - w - 1], d[q - w + 1]) + diagonal)
        } } }
        for y in stride(from: h - 2, through: 0, by: -1) { for span in [spans[y].1, spans[y].0] { for x in span.reversed() where x > 0 && x < w - 1 {
            let q = y * w + x
            d[q] = min(d[q], d[q + 1] + 1, d[q + w] + 1, min(d[q + w - 1], d[q + w + 1]) + diagonal)
        } } }
    }
    let away = distance
    // Sums along the rows of what lies just past: cells, bare paper, brightness and its square.
    struct Sums { var cells: Int32 = 0, bare: Int32 = 0; var square: Float = 0, r: Float = 0, g: Float = 0, b: Float = 0 }
    var sums = [Sums](repeating: Sums(), count: h * (w + 1)), bares = [Bool](repeating: false, count: n)
    bares.withUnsafeMutableBufferPointer { bare in
    sums.withUnsafeMutableBufferPointer { rows in
        concurrentBands(h) { band in
            for y in band {
                var t = Sums()
                for x in 0..<w {
                    let q = y * w + x
                    if away[q] > pastFrom, away[q] <= past, inset[q] < far, x > 0, y > 0, x < w - 1, y < h - 1 {
                        // The mean of three by three cells: the photo's grain is not print.
                        var c = (Float(0), Float(0), Float(0))
                        for i in [q - w, q, q + w] {
                            c.0 += r[i - 1] + r[i] + r[i + 1]; c.1 += g[i - 1] + g[i] + g[i + 1]; c.2 += b[i - 1] + b[i] + b[i + 1]
                        }
                        c = (c.0 / 9, c.1 / 9, c.2 / 9)
                        let l = c.0 + c.1 + c.2
                        t.cells += 1; t.r += c.0; t.g += c.1; t.b += c.2; t.square += l * l
                        if let p = paperAt(q) {
                            let pl = p.0 + p.1 + p.2 + 1, ll = l + 1
                            if L.paperLight.contains(l / pl),
                               max(abs(c.0 / ll - p.0 / pl), abs(c.1 / ll - p.1 / pl), abs(c.2 / ll - p.2 / pl)) <= L.paperTint { t.bare += 1; bare[q] = true }
                        }
                    }
                    rows[y * (w + 1) + x + 1] = t
                }
            }
        }
    } }
    let rows = sums, bare = bares
    // Straight inwards from the edge the piece must end, and bare paper follow: what runs on
    // into the page is the page's.
    func endsInwards(_ q: Int) -> Bool {
        let s = sides[Int(sideOf[q])], flat = abs(s.n.y) > abs(s.n.x)
        let step = flat ? (s.n.y > 0 ? -w : w) : (s.n.x > 0 ? -1 : 1)
        var i = q
        while inset[i] > 0, away[i] <= pastFrom {
            guard inset[i] <= reach + pastFrom, !like[i] || piece[i] || cleaned[i] else { return false }
            i += step
            guard i >= 0, i < n else { return false }
        }
        guard inset[i] > 0 else { return false }
        for _ in 0..<Int(past - pastFrom) {
            guard i >= 0, i < n else { return false }
            if away[i] > pastFrom, away[i] <= past, !bare[i] { return false }
            i += step
        }
        return true
    }
    // Each piece is judged cell by cell where something lies just past it; its outer part goes
    // with the nearest part that was judged.
    let side = Int(L.pastAlong * per), needed = Int32(per * per / 1e6)
    var verdict = [Int8](repeating: -1, count: n)
    queue.removeAll(keepingCapacity: true)
    for q in found {
        let x = q % w, y = q / w, x0 = max(0, x - side), x1 = min(w, x + side + 1)
        var t = Sums()
        for yy in max(0, y - side)..<min(h, y + side + 1) {
            let a = rows[yy * (w + 1) + x0], c = rows[yy * (w + 1) + x1]
            t.cells += c.cells - a.cells; t.bare += c.bare - a.bare; t.square += c.square - a.square
            t.r += c.r - a.r; t.g += c.g - a.g; t.b += c.b - a.b
        }
        guard t.cells >= needed else { continue }
        let k = Float(t.cells), here = (t.r / k, t.g / k, t.b / k), m = here.0 + here.1 + here.2
        let spread = max(0, t.square / k - m * m).squareRoot()
        // Table beside the paper right behind it, not only beside the brightest paper near by:
        // paper that falls into shade has the greys of the surroundings too.
        let s = Int(source[q])
        let ax = (r[s] - here.0, g[s] - here.1, b[s] - here.2)
        let f = ((r[q] - here.0) * ax.0 + (g[q] - here.1) * ax.1 + (b[q] - here.2) * ax.2) / (ax.0 * ax.0 + ax.1 * ax.1 + ax.2 * ax.2 + 1)
        let table = unlike(s, here) && f >= Float(TrimLimits.rimShare)
        verdict[q] = table && Double(t.bare) >= L.bareShare * Double(t.cells) && spread <= L.evenSpread * m && endsInwards(q) ? 1 : 0
        queue.append(q)
    }
    head = 0
    while head < queue.count {
        let q = queue[head]; head += 1
        around(q) { if piece[$0], inset[$0] > 0, verdict[$0] < 0 { verdict[$0] = verdict[q]; queue.append($0) } }
    }

    // The paper's edge is a smooth line. Where paper runs out into shade the colours give out
    // cell by cell, and what is taken leaves a frayed edge: there it stays.
    func withEvenEdge(_ go: [Int]) -> [Int] {
        let most = max(w, h), step = Int(cells(L.edgeStep)), window = Int(cells(L.edgeWindow))
        func along(_ q: Int) -> Int { abs(sides[Int(sideOf[q])].n.y) > 0.7 ? q % w : q / w }
        /// Means over `reach` places to either side, of the places that count.
        func means(_ v: [Float], _ counts: [Bool], _ reach: Int) -> [Float] {
            var sum: [Float] = [0], many: [Float] = [0]
            for (x, c) in zip(v, counts) { sum.append(sum[sum.count - 1] + (c ? x : 0)); many.append(many[many.count - 1] + (c ? 1 : 0)) }
            return v.indices.map { let a = max(0, $0 - reach), c = min(v.count, $0 + reach + 1); return (sum[c] - sum[a]) / max(1, many[c] - many[a]) }
        }
        var depth = [[Float]](repeating: [Float](repeating: 0, count: most), count: 4), taken = depth, light = depth, seen = depth, room = depth
        eachNear { q in if cleaned[q] { depth[Int(sideOf[q])][along(q)] = max(depth[Int(sideOf[q])][along(q)], inset[q]) } }
        // How light the outermost of what stays would be, beside the paper near by.
        let notch = cells(L.notch), cleanedTo = depth
        eachNear { q in
            let k = Int(sideOf[q]), over = inset[q] - cleanedTo[k][along(q)]
            room[k][along(q)] = max(room[k][along(q)], inset[q])
            guard inset[q] > 0, over > 0, over <= notch, let p = paperAt(q) else { return }
            light[k][along(q)] += (r[q] + g[q] + b[q]) / (p.0 + p.1 + p.2); seen[k][along(q)] += 1
        }
        for q in go { depth[Int(sideOf[q])][along(q)] = max(depth[Int(sideOf[q])][along(q)], inset[q]); taken[Int(sideOf[q])][along(q)] += 1 }
        var even: [[Bool]] = (0..<4).map { k in
            // In a corner the next side begins before the piece ends: no edge is seen there.
            let counts = (0..<most).map { depth[k][$0] < room[k][$0] - 1 }
            let course = means(depth[k], counts, step)
            let rough = means((0..<most).map { abs(depth[k][$0] - course[$0]) }, counts, window), much = means(taken[k], counts, window)
            return (0..<most).map { rough[$0] <= max(cells(L.edgeFray), L.frayShare * much[$0]) }
        }
        // Nor does it end in a notch cut out of a shaded strip: a piece whose like stays right
        // beside it is no scrap. Such a run is taken back from its end.
        for k in 0..<4 {
            var ends = Array(0..<most)
            while let p = ends.popLast() {
                guard even[k][p], taken[k][p] > 0 else { continue }
                for o in [p - 1, p + 1] where o >= 0 && o < most && !(even[k][o] && taken[k][o] > 0) {
                    if depth[k][p] - cleanedTo[k][o] > notch, seen[k][o] > 0, L.shaded.contains(light[k][o] / seen[k][o]) {
                        even[k][p] = false
                        ends += [p - 1, p + 1].filter { $0 >= 0 && $0 < most }
                        break
                    }
                }
            }
        }
        return go.filter { even[Int(sideOf[$0])][along($0)] }
    }

    // What stands alone now, touching nothing but what was cleaned, goes too when it is small:
    // a grain unlike the rest of the surroundings, or a somewhat larger piece of their colour.
    var clear = [Bool](repeating: false, count: n), grainOf = [Int32](repeating: 0, count: n)
    var go = found.filter { verdict[$0] == 1 }
    for q in go { clear[q] = true }
    var grains: Int32 = 0, loosened: [Int] = []
    let loose = Int(L.loosePiece * per * per)
    for q in go {
        around(q) { first in
            func open(_ c: Int) -> Bool { !clear[c] && paintedOf[c] == 0 && inset[c] > 1 }
            guard open(first), grainOf[first] == 0 else { return }
            grains += 1
            var grain = [first], k = 0, small = true
            grainOf[first] = grains
            while k < grain.count, small {
                around(grain[k]) { c in
                    guard open(c), grainOf[c] != grains else { return }
                    // Met before: a part of something larger.
                    if grainOf[c] != 0 { small = false; return }
                    grainOf[c] = grains; grain.append(c)
                }
                if grain.count > loose { small = false }
                k += 1
            }
            // Most of the larger piece must have their colour; its ends are blur.
            if small, grain.count > Int(needed), 2 * grain.reduce(0, { $0 + (like[$1] ? 1 : 0) }) < grain.count { small = false }
            if small { go += grain; loosened += grain }
        }
    }

    go = withEvenEdge(go)

    // The outermost cells, half outside, join no pieces; they go with the one they lie by.
    for q in loosened { around(q) { if !clear[$0], !cleaned[$0], inset[$0] > 0, inset[$0] <= 1 { clear[$0] = true; go.append($0) } } }

    // Pixels of the edge's own cells may lie inside it.
    for q in go where inset[q] <= 1.5 { around(q) { if !clear[$0], inset[$0] <= 0, inset[$0] > -1 { clear[$0] = true; go.append($0) } } }

    var painted: [Int] = []
    for q in go {
        guard let p = paperAt(q) else { continue }
        let c = (UInt8(p.0.rounded()), UInt8(p.1.rounded()), UInt8(p.2.rounded()))
        for yy in ((q / w) * cell)..<((q / w + 1) * cell) {
            for xx in ((q % w) * cell)..<((q % w + 1) * cell) {
                let i = (yy * image.width + xx) * 3
                image.pixels[i] = c.0; image.pixels[i + 1] = c.1; image.pixels[i + 2] = c.2
                painted.append(i)
            }
        }
    }
    return painted
}
