import Foundation

// The last steps on the flattened picture of a page whose outline was found.
//
//   1. The picture is made a few millimetres larger than the outline's box, so that the
//      table shows on every side.
//   2. Along each side the place where table gives way to paper is looked for, station
//      by station. The outline's sides are straight lines; the paper's edge in the flat
//      picture is not quite (it kinks a little at creases the fold model put a few
//      millimetres off). The result is a curve per side: the outline's side, moved in or
//      out by up to a few millimetres at each station.
//   3. The light is evened (Shading.swift), everything outside the curves is painted
//      white, and the picture is cropped to what is left: no table, no margin.
//   4. When the page is shaped like a common paper size the picture is resampled to be
//      exactly that paper at the picture's DPI.
//
// The trim errs towards keeping: where no clear step from table to something else is
// seen the straight side stands, and a station may move the edge into the outline only
// when what lies between is the table's own colour.

public struct TrimOptions {
    // MARK: Switches: an on/off for a rule (2)
    /// A curled-up corner or a lifted edge bows out past the outline's straight side,
    /// further than `reachOut`. Where what lies past the trimmed edge is not the table,
    /// the paper is followed outward this much further at most, meters, and kept.
    public var followOverhang = true
    /// What lies outside the paper is painted the paper's own white (the evened white,
    /// or the paper's colour when the light is not evened), so that the picture is one
    /// clean sheet to its corners; off, it is painted white.
    public var paperFill = true
    // MARK: Weights: limits and terms of a score or an energy (2)
    /// How far inside.
    public var reachIn = 0.012
    /// A side with fewer stations than this share showing a clear step is left straight.
    public var minValidShare = 0.75
    public init() {}
}

/// Settled numbers beside `TrimOptions`: no caller sets them.
enum TrimLimits {
    // MARK: Sensor facts: measured once
    /// A sample is the table's when it is within this of the table's colour (levels,
    /// largest channel difference), or a darker shade of it (the page's own shadow).
    static let tableTolerance = 20.0
    /// What lies inside the edge must differ from the table by this at least.
    static let minContrast = 30.0
    /// Paper past the edge may be this much more coloured than the page (largest less
    /// smallest channel, 0…255), and print on it this long across, meters.
    static let overhangTint = 30.0
    /// One surface seen just inside the edge and just past it is one colour, within this (levels, largest channel
    /// difference, of 255): the same allowance as for the table's own colour.
    static let overhangColourStep = tableTolerance
    // MARK: Weights: limits and terms of a score or an energy
    /// A side of a rectangular sheet comes out of the unrolling leaning less than this from the direction the
    /// sheet's sides name between them (their middle one, by length), degrees. A side that leans more is not a side
    /// of the rectangle (a torn or cut end), and does not say how the page is squared. On the dev set's 157 squared
    /// scans 148 lean under 3 degrees at their worst side. Of the sheets that are not a common paper's size the most
    /// is 5.0 (a book whose outline is off), and the two torn ends lean 7.0 and 8.7: the limit stands between. It
    /// rests on those two scans of one receipt.
    static let sideLeanTheUnrollingLeavesDeg = 5.5
    /// How far outside the outline's side the paper's edge may be found, meters.
    static let reachOut = 0.008
    /// A side is followed only when at least this share of what lies outside it is one
    /// plain colour (the table), give or take its shade.
    static let minPlainShare = 0.6
    static let overhangReach = 0.035
    /// Paper must run this far past the trimmed edge to count as overhang, meters.
    static let overhangMin = 0.0015
    /// ... and over this length of the side, meters.
    static let overhangRun = 0.005
    /// Overhang is looked for only when some side lies this plainly on one colour (the
    /// table is then known), and on a side of which at least `overhangTableShare`
    /// shows that table at the end of the ordinary reach (a page lying on a larger
    /// sheet has no table to stop at).
    static let overhangPlainShare = 0.8
    static let overhangTableShare = 0.3
    static let overhangInk = 0.006
    /// A sheet that bows out leaves the side by degrees. What stands out this far at once, meters, where it
    /// begins away from a corner, is another thing beside the page.
    static let overhangLeavesAt = 0.008
    /// The trimmed edge is a line through stations; the paper's own edge wanders a
    /// little about it, and its last pixels are part table. From the trimmed edge
    /// inwards, what is still table (or part table) is given the paper's colour, as far
    /// as the first pixel that is paper and no further than this, meters. Never done
    /// where table and paper are too alike to tell apart. A table with no colour of its
    /// own (grey, black) cannot be told from grey print: there the reach is `rimReachGrey`.
    static let rimReach = 0.006
    static let rimReachGrey = 0.0015
    /// A pixel is part table when it lies this share of the way, at least, from the
    /// paper's colour to the table's (or to a darker shade of the table's).
    static let rimShare = 0.25
    // MARK: Method: a step size, a count or a grid of the arithmetic
    /// Table shown round the outline's box in the working picture, meters.
    static let workMargin = 0.010
    /// Distance between stations along a side, and between samples across it, meters.
    static let station = 0.001
    static let sample = 0.00025
    /// Stations over which the edge's place is smoothed (a median, so a kink stays).
    static let smoothStations = 7
    /// A run of stations with no clear edge this long or shorter takes the edge's place
    /// from the stations either side, even inside the straight side.
    static let bridgeStations = 15
    /// The edge is taken this far inside the half-way point of the step, so that pixels
    /// that are part table do not stay, meters.
    static let inset = 0.0003
}

/// One side of the page as found in the picture: the outline's side from `a` along the
/// unit vector `d`, with `n` the unit normal pointing out of the page, and the edge's
/// offset along `n` (pixels, positive outwards) at stations `spacing` pixels apart.
public struct TrimSide: Equatable {
    public var a: Vec2
    public var d: Vec2
    public var n: Vec2
    public var length: Double
    public var spacing: Double
    public var offsets: [Double]
    /// Stations at which a clear step was seen.
    public var found: Int
    /// Share of the side that lies on one plain surface, 0…1.
    public var plainShare: Double
    /// The table's colour along this side (r, g, b), when it was read.
    public var table: [Double] = []
    /// Where the paper runs on past the ordinary reach (a curled-up corner): the edge's
    /// offset at each station, never inside `offsets`. Empty when there is none. The
    /// page's size and its four corners are still taken from `offsets` alone.
    public var overhang: [Double] = []
    /// Stations at which the overhang was still paper where the picture ends.
    public var overhangCut = 0
    func offset(at u: Double) -> Double {
        guard !offsets.isEmpty else { return 0 }
        let f = u / spacing
        var i = 0, w = 0.0
        if f <= 0 { i = 0 } else if f >= Double(offsets.count - 1) { i = offsets.count - 1 } else { i = Int(f); w = f - Double(i) }
        let j = min(offsets.count - 1, i + 1)
        let base = offsets[i] * (1 - w) + offsets[j] * w
        guard overhang.count == offsets.count else { return base }
        return max(base, overhang[i] * (1 - w) + overhang[j] * w)
    }

    /// The farthest the overhang stands past the ordinary trimmed edge, pixels.
    var overhangMost: Double {
        guard overhang.count == offsets.count else { return 0 }
        var m = 0.0
        for j in 0..<offsets.count { m = max(m, overhang[j] - offsets[j]) }
        return m
    }
}

public struct PageTrim: Equatable {
    public var sides: [TrimSide]

    /// True when the pixel centre lies outside the page.
    func isOutside(_ x: Double, _ y: Double) -> Bool {
        for s in sides {
            let rx = x - s.a.x, ry = y - s.a.y
            let v = rx * s.n.x + ry * s.n.y
            if v > s.offset(at: rx * s.d.x + ry * s.d.y) { return true }
        }
        return false
    }
}

/// Looks along each side of the outline (`page`, four corners in pixels, either winding)
/// for the paper's edge. Never fails: a side with no clear edge comes back straight.
public func findPageTrim(_ image: RGB8Image, page: [Vec2], pixelsPerMeter ppm: Double,
                         options o: TrimOptions = TrimOptions()) -> PageTrim? {
    guard page.count == 4, ppm > 0 else { return nil }
    var area = 0.0
    for i in 0..<4 {
        let a = page[i], b = page[(i + 1) % 4]
        area += a.x * b.y - b.x * a.y
    }
    guard abs(area) > 1 else { return nil }
    let sign = area > 0 ? 1.0 : -1.0
    let w = image.width, h = image.height
    let spacing = max(1, TrimLimits.station * ppm), step = max(0.5, TrimLimits.sample * ppm)
    let out = TrimLimits.reachOut * ppm, inn = o.reachIn * ppm
    // The table is read between `out` and a millimetre beyond.
    let refSpan = max(2, Int((0.001 * ppm / step).rounded()))
    let nOut = Int((out / step).rounded()), nIn = Int((inn / step).rounded())
    // Samples run from k = 0 (farthest out) inwards; a millimetre more is read inside
    // the reach to know what lies inside an edge found at its limit.
    let innerSpan = max(3, Int((0.00125 * ppm / step).rounded()))
    let count = refSpan + nOut + nIn + innerSpan
    func v(_ k: Int) -> Double { out + Double(refSpan) * step - (Double(k) + 0.5) * step }

    var sides: [TrimSide] = []
    image.pixels.withUnsafeBufferPointer { px in
        func read(_ x: Double, _ y: Double) -> (Double, Double, Double)? {
            let xi = Int(x.rounded()), yi = Int(y.rounded())
            guard xi >= 0, yi >= 0, xi < w, yi < h else { return nil }
            let i = (yi * w + xi) * 3
            return (Double(px[i]), Double(px[i + 1]), Double(px[i + 2]))
        }
        for i in 0..<4 {
            let a = page[i], b = page[(i + 1) % 4]
            let dx = b.x - a.x, dy = b.y - a.y
            let len = (dx * dx + dy * dy).squareRoot()
            guard len > 4 * spacing else {
                sides.append(TrimSide(a: a, d: Vec2(1, 0), n: Vec2(0, 0), length: len, spacing: spacing, offsets: [0], found: 0, plainShare: 0))
                continue
            }
            let d = Vec2(dx / len, dy / len)
            // Outward: to the right of the direction of travel for a positive area in
            // image coordinates turned the other way.
            let n = Vec2(d.y * sign, -d.x * sign)
            let stations = Int(len / spacing) + 1
            var raw = [Double?](repeating: nil, count: stations)
            var profiles = [[(Double, Double, Double)]?](repeating: nil, count: stations)
            for j in 0..<stations {
                let u = Double(j) * spacing
                var profile = [(Double, Double, Double)](repeating: (0, 0, 0), count: count)
                var ok = true
                for k in 0..<count {
                    let off = v(k)
                    var r = 0.0, g = 0.0, bl = 0.0, m = 0.0
                    for e in -1...1 {
                        let uu = u + Double(e) * spacing / 3
                        if let c = read(a.x + d.x * uu + n.x * off, a.y + d.y * uu + n.y * off) {
                            r += c.0; g += c.1; bl += c.2; m += 1
                        }
                    }
                    if m == 0 { ok = false; break }
                    profile[k] = (r / m, g / m, bl / m)
                }
                if ok { profiles[j] = profile }
            }
            // The table along this side: the middle colour of what lies farthest out.
            var outer: [[Double]] = [[], [], []]
            for case let p? in profiles {
                var t = (0.0, 0.0, 0.0)
                for k in 0..<refSpan { t.0 += p[k].0; t.1 += p[k].1; t.2 += p[k].2 }
                outer[0].append(t.0 / Double(refSpan)); outer[1].append(t.1 / Double(refSpan)); outer[2].append(t.2 / Double(refSpan))
            }
            var sideTable: (Double, Double, Double)? = nil
            var plain = 0.0
            if outer[0].count >= 8 {
                let unsorted = outer
                for c in 0..<3 { outer[c].sort() }
                let mid = outer[0].count / 2
                let t = (outer[0][mid], outer[1][mid], outer[2][mid])
                sideTable = t
                // How much of the side lies on that one colour (or a shade of it).
                var like = 0
                for q in 0..<unsorted[0].count {
                    let c = (unsorted[0][q], unsorted[1][q], unsorted[2][q])
                    if PaperModel.sideTableLike(c, table: t) { like += 1 }
                }
                plain = Double(like) / Double(unsorted[0].count)
            }
            // A side that does not lie on one plain surface (a page among other papers)
            // is left straight: there is no telling table from page there.
            guard plain >= TrimLimits.minPlainShare else {
                sides.append(TrimSide(a: a, d: d, n: n, length: len, spacing: spacing,
                                      offsets: [Double](repeating: 0, count: stations), found: 0, plainShare: plain,
                                      table: sideTable.map { [$0.0, $0.1, $0.2] } ?? []))
                continue
            }
            var seen = 0
            for j in 0..<stations {
                guard let p = profiles[j] else { continue }
                if let e = edgeOffset(p, sideTable: sideTable, refSpan: refSpan, innerSpan: innerSpan, step: step, v: v) {
                    raw[j] = e.offset
                    if e.seen { seen += 1 }
                }
            }
            // Smooth: a median over neighbouring stations that saw an edge.
            let found = seen
            var offs = [Double](repeating: 0, count: stations)
            var side: TrimSide? = nil
            if Double(found) >= o.minValidShare * Double(stations) {
                let half = max(1, TrimLimits.smoothStations / 2)
                var med = [Double?](repeating: nil, count: stations)
                for j in 0..<stations {
                    var win: [Double] = []
                    for q in max(0, j - half)...min(stations - 1, j + half) { if let r = raw[q] { win.append(r) } }
                    if win.count > half { win.sort(); med[j] = win[win.count / 2] }
                }
                // A reading its neighbour agrees with stands as it is (a notch or a tab
                // a few millimetres wide is real); a lone one yields to the median.
                let agree = 0.00075 * ppm
                for j in 0..<stations {
                    guard let r = raw[j], med[j] != nil else { continue }
                    let before = j > 0 ? raw[j - 1] : nil, after = j + 1 < stations ? raw[j + 1] : nil
                    if let b = before, abs(b - r) <= agree { med[j] = r } else if let a = after, abs(a - r) <= agree { med[j] = r }
                }
                // Stations with no edge: between two that have one, the line between
                // them, but never inside the straight side.
                var last: Int? = nil
                for j in 0..<stations {
                    guard let m = med[j] else { continue }
                    offs[j] = m
                    // A short run with no edge takes its neighbours' word; a long one
                    // does too, but is never put inside the straight side.
                    if let l = last, j - l > 1, let ml = med[l] {
                        let short = j - l <= TrimLimits.bridgeStations
                        for q in (l + 1)..<j {
                            let f = Double(q - l) / Double(j - l)
                            let e = ml * (1 - f) + m * f
                            offs[q] = short ? e : max(0, e)
                        }
                    } else if last == nil {
                        for q in 0..<j { offs[q] = j <= TrimLimits.bridgeStations ? m : max(0, m) }
                    }
                    last = j
                }
                if let l = last, let ml = med[l] {
                    for q in (l + 1)..<stations where q < stations {
                        offs[q] = stations - 1 - l <= TrimLimits.bridgeStations ? ml : max(0, ml)
                    }
                }
                let inset = TrimLimits.inset * ppm
                func setIn(_ e: inout [Double]) {
                    let bridged = e
                    for j in 0..<stations where med[j] != nil || bridged[j] != 0 { e[j] = max(-inn, min(out, e[j] - inset)) }
                }
                setIn(&offs)
                side = TrimSide(a: a, d: d, n: n, length: len, spacing: spacing, offsets: offs, found: found, plainShare: plain,
                                table: sideTable.map { [$0.0, $0.1, $0.2] } ?? [])
            }
            sides.append(side ?? TrimSide(a: a, d: d, n: n, length: len, spacing: spacing, offsets: offs, found: found, plainShare: plain,
                                          table: sideTable.map { [$0.0, $0.1, $0.2] } ?? []))
        }
    }
    var trim = PageTrim(sides: sides)
    if o.followOverhang { followOverhang(image, trim: &trim, pixelsPerMeter: ppm, options: o) }
    return trim
}

/// What is seen of a stretch of something that stands out past the trimmed edge, and is as bright as paper. The sheet
/// itself running on (a curled corner, a page that arches) is one surface with what lies inside the edge, and
/// its outline is one curve with the side: it leaves the side by degrees, or comes round a corner. Another
/// thing beside or under the page, another sheet, a book's jacket, a slab on the table, begins at the page's edge with
/// a colour of its own, and stands out at once.
struct OverhangEvidence {
    /// The colour across the edge, just past it against just inside it: the middle station's difference, levels.
    var colourStep = 0.0
    /// How far it stands out where it begins away from a corner, meters; 0 where it reaches both corners.
    var leavesAt = 0.0
    /// The one score: 1 is what either measure says alone at its limit.
    var againstTheSheet: Double { colourStep / TrimLimits.overhangColourStep + leavesAt / TrimLimits.overhangLeavesAt }
    var sheetRunsOn: Bool { againstTheSheet < 1 }
}

/// Paper that runs on past the trimmed edge: a curled-up corner, or an edge lifted off
/// the table, shows in the flat picture as a bulge beyond the outline's straight side,
/// and it carries print like the rest of the page. At each station the picture is read
/// outward from the trimmed edge until the table shows for a millimetre. What lies
/// between is kept when it is as bright as paper for the most part, stands at least
/// `overhangMin` out, neighbouring stations agree, and the stretch is one sheet with the
/// page (`OverhangEvidence`). The table must be known (one side at least lies plainly on
/// it) and must show along the side elsewhere.
func followOverhang(_ image: RGB8Image, trim: inout PageTrim, pixelsPerMeter ppm: Double, options o: TrimOptions) {
    guard trim.sides.count == 4, TrimLimits.overhangReach > 0 else { return }
    // The table: from the side that lies most plainly on one colour.
    guard let best = trim.sides.filter({ $0.table.count == 3 }).max(by: { $0.plainShare < $1.plainShare }),
          best.plainShare >= TrimLimits.overhangPlainShare else { return }
    let t = (best.table[0], best.table[1], best.table[2])
    let tl = t.0 + t.1 + t.2
    let w = image.width, h = image.height
    let step = max(0.5, TrimLimits.sample * ppm)
    let out = TrimLimits.reachOut * ppm, far = TrimLimits.overhangReach * ppm
    let tableRun = max(2, Int((0.001 * ppm / step).rounded()))
    func dist(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        max(abs(a.0 - b.0), abs(a.1 - b.1), abs(a.2 - b.2))
    }
    image.pixels.withUnsafeBufferPointer { px in
        func read(_ x: Double, _ y: Double) -> (Double, Double, Double)? {
            let xi = Int(x.rounded()), yi = Int(y.rounded())
            guard xi >= 0, yi >= 0, xi < w, yi < h else { return nil }
            let i = (yi * w + xi) * 3
            return (Double(px[i]), Double(px[i + 1]), Double(px[i + 2]))
        }
        for si in 0..<4 {
            let s = trim.sides[si]
            let edge = s.offsets
            let n = edge.count
            guard n >= 8, s.n.x != 0 || s.n.y != 0 else { continue }
            func at(_ j: Int, _ v: Double) -> (Double, Double, Double)? {
                var r = 0.0, g = 0.0, b = 0.0, m = 0.0
                for e in -1...1 {
                    let u = Double(j) * s.spacing + Double(e) * s.spacing / 3
                    if let c = read(s.a.x + s.d.x * u + s.n.x * v, s.a.y + s.d.y * u + s.n.y * v) { r += c.0; g += c.1; b += c.2; m += 1 }
                }
                return m == 3 ? (r / 3, g / 3, b / 3) : nil
            }
            // The paper's brightness: the brighter half of what lies 3 mm inside the side.
            var lums: [Double] = [], tints: [Double] = []
            for j in 0..<n {
                if let c = at(j, -0.003 * ppm) {
                    lums.append(c.0 + c.1 + c.2)
                    tints.append(max(c.0, c.1, c.2) - min(c.0, c.1, c.2))
                }
            }
            guard lums.count >= 8 else { continue }
            lums.sort(); tints.sort()
            let rimL = lums[lums.count * 3 / 4]
            let pageL = rimL
            // Paper past the edge must look like the page: as bright for the most part,
            // and no more coloured (a second surface under the page, wood say, is not it).
            let pageTint = tints[tints.count / 2]
            func isPaper(_ c: (Double, Double, Double)) -> Bool {
                PaperModel.overhangPaper(c, pageL: pageL, pageTint: pageTint)
            }
            let inkRun = max(2, Int((TrimLimits.overhangInk * ppm / step).rounded()))
            let seam = 0.002 * ppm
            // A darker shade of the table is its shadow, when the page is the brighter.
            let shade = pageL > tl + 3 * TrimLimits.minContrast && tl > 60
            guard dist((pageL / 3, pageL / 3, pageL / 3), t) > TrimLimits.minContrast || abs(pageL - tl) > 3 * TrimLimits.minContrast else { continue }
            func isTable(_ c: (Double, Double, Double)) -> Bool {
                PaperModel.overhangTable(c, table: t, tl: tl, shade: shade)
            }
            // The table must show along this side at the end of the ordinary reach.
            var shows = 0, looked = 0
            for j in 0..<n { if let c = at(j, out + 0.0005 * ppm) { looked += 1; if isTable(c) { shows += 1 } } }
            guard looked >= 8, Double(shows) >= TrimLimits.overhangTableShare * Double(looked) else { continue }
            var ext = [Double?](repeating: nil, count: n)
            var cut = [Bool](repeating: false, count: n)
            /// The colour of the brighter quarter of what is seen at station `j` from `a` to `b`: print on paper
            /// (words, a few millimetres of dark) leaves it the paper's. Nil where too little is seen.
            func brighter(_ j: Int, from a: Double, to b: Double) -> (Double, Double, Double)? {
                var l: [(Double, Double, Double)] = []
                var v = a
                while v <= b { if let c = at(j, v) { l.append(c) }; v += step }
                guard l.count >= 4 else { return nil }
                l.sort { $0.0 + $0.1 + $0.2 < $1.0 + $1.1 + $1.2 }
                return l[l.count * 3 / 4]
            }
            for j in 0..<n {
                let start = edge[j]
                // The edge is the last sample that looks like paper. Print on it is let
                // by (a few millimetres of dark), but a long stretch that is neither
                // paper nor table ends the walk: something else lies there.
                var v = start, last = start, run = 0, other = 0, seen = 0, bright = 0, seenAtLast = 0, brightAtLast = 0
                while v + step <= out + far {
                    v += step
                    guard let c = at(j, v) else { cut[j] = other == 0; break }
                    if isTable(c) {
                        run += 1
                        // Table right at the edge, however thin a line of it, is the
                        // page's own edge: what lies past it is another sheet.
                        if run >= tableRun || v - start <= seam { break }
                    } else {
                        run = 0; seen += 1
                        if isPaper(c) {
                            other = 0; bright += 1
                            last = v; seenAtLast = seen; brightAtLast = bright
                        } else {
                            other += 1
                            if other >= inkRun { break }
                        }
                    }
                }
                guard last - start >= TrimLimits.overhangMin * ppm, brightAtLast * 2 >= seenAtLast else { cut[j] = false; continue }
                ext[j] = last
            }
            // Neighbours must agree: most stations over `overhangRun` show it.
            let half = max(1, Int((TrimLimits.overhangRun / 2 / TrimLimits.station).rounded()))
            var smooth = [Double](repeating: 0, count: n)
            var any = false, cutCount = 0
            for j in 0..<n {
                smooth[j] = edge[j]
                var win: [Double] = []
                let lo = max(0, j - half), hi = min(n - 1, j + half)
                for q in lo...hi { if let e = ext[q] { win.append(e) } }
                guard win.count * 5 >= (hi - lo + 1) * 3 else { continue }
                win.sort()
                let e = ext[j] ?? win[win.count / 2]
                if e > smooth[j] { smooth[j] = e; any = true; if cut[j] { cutCount += 1 } }
            }
            // Each stretch that stands out is asked whether it is the sheet running on (`OverhangEvidence`).
            if any {
                let corner = max(1, n * 2 / 25), near = 0.0005 * ppm, look = 0.0065 * ppm
                any = false; cutCount = 0
                var j = 0
                while j < n {
                    guard smooth[j] > edge[j] else { j += 1; continue }
                    var e = j, steps: [Double] = []
                    while e < n, smooth[e] > edge[e] {
                        let beyond = min(look, max(3 * near, smooth[e] - edge[e]))
                        if let inside = brighter(e, from: edge[e] - look, to: edge[e] - near),
                           let past = brighter(e, from: edge[e] + near, to: edge[e] + beyond) { steps.append(dist(inside, past)) }
                        e += 1
                    }
                    steps.sort()
                    var seen = OverhangEvidence()
                    if !steps.isEmpty { seen.colourStep = steps[steps.count / 2] }
                    if j >= corner { seen.leavesAt = (smooth[j] - edge[j]) / ppm }
                    if e <= n - corner { seen.leavesAt = max(seen.leavesAt, (smooth[e - 1] - edge[e - 1]) / ppm) }
                    if seen.sheetRunsOn {
                        any = true
                        for q in j..<e where cut[q] { cutCount += 1 }
                    } else {
                        for q in j..<e { smooth[q] = edge[q] }
                    }
                    j = e
                }
            }
            if any {
                trim.sides[si].overhang = smooth
                trim.sides[si].overhangCut = cutCount
            }
        }
    }
}

/// Where table gives way to something else along one profile across a side. Samples run
/// from outside the page inwards; `v(k)` is sample k's offset from the outline's side,
/// positive outwards. Nil when the table is not plain at this station or no step is seen.
private func edgeOffset(_ p: [(Double, Double, Double)], sideTable: (Double, Double, Double)?, refSpan: Int,
                        innerSpan: Int, step: Double, v: (Int) -> Double) -> (offset: Double, seen: Bool)? {
    func dist(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        max(abs(a.0 - b.0), abs(a.1 - b.1), abs(a.2 - b.2))
    }
    // The table: what lies farthest out here, if that is one plain colour, and the
    // side's own table colour.
    var local = (0.0, 0.0, 0.0)
    for k in 0..<refSpan { local.0 += p[k].0; local.1 += p[k].1; local.2 += p[k].2 }
    local = (local.0 / Double(refSpan), local.1 / Double(refSpan), local.2 / Double(refSpan))
    var tables: [(Double, Double, Double)] = []
    if !(0..<refSpan).contains(where: { dist(p[$0], local) > TrimLimits.tableTolerance }) { tables.append(local) }
    if let t = sideTable { tables.append(t) }
    guard !tables.isEmpty else { return nil }
    // Is the page brighter than the table? Then a darker shade of the table's colour is
    // still table (the page's shadow on it). Judged by the innermost samples.
    var inner = (0.0, 0.0, 0.0)
    for k in (p.count - innerSpan)..<p.count { inner.0 += p[k].0; inner.1 += p[k].1; inner.2 += p[k].2 }
    let innerL = (inner.0 + inner.1 + inner.2) / Double(innerSpan)
    func isTable(_ c: (Double, Double, Double)) -> Bool {
        PaperModel.profileTable(c, tables: tables, innerL: innerL)
    }
    // The outermost samples must be table, or there is nothing to step from.
    guard isTable(p[0]), isTable(p[refSpan - 1]) else { return nil }
    // The first sample, going in, from which three in a row are not the table.
    let limit = p.count - innerSpan
    var first: Int? = nil
    var k = refSpan
    while k < limit {
        if !isTable(p[k]) && !isTable(p[k + 1]) && !isTable(p[k + 2]) { first = k; break }
        k += 1
    }
    // Table all the way in: the edge is further in than was looked. The innermost place
    // looked at stands for it (the caller uses it only on a side whose other stations
    // show a clear edge, so a page of the table's own colour is not cut).
    //
    // Not so when the outermost samples are not the side's table at all: that is the
    // paper itself running on past the reach (a curled-up corner), taken for table only
    // because it is one plain colour. Nothing is cut there.
    if first == nil {
        if let t = sideTable, !tables.dropLast().isEmpty {
            let tl = t.0 + t.1 + t.2, ll = local.0 + local.1 + local.2
            let k = min(1.0, max(0.35, ll / max(1, tl)))
            if dist(local, (t.0 * k, t.1 * k, t.2 * k)) > TrimLimits.tableTolerance { return nil }
        }
        return (v(limit - 1), false)
    }
    guard var f = first, f > refSpan else { return nil }
    // Something lying beside the page is not the page: if, further in, the table shows
    // again for two millimetres (its own colour, not a shade), look for the edge again
    // from there. Only as far in as a few millimetres past the outline's side, so that
    // print of the table's colour deeper in the page is never taken for table.
    func isPlainTable(_ c: (Double, Double, Double)) -> Bool { PaperModel.profilePlainTable(c, tables: tables) }
    let run = max(4, Int((0.002 / TrimLimits.sample).rounded()))
    var q0 = f + 1
    while q0 + run < limit, v(q0 + run) > -0.004 * (1 / TrimLimits.sample) * step {
        if (q0..<(q0 + run)).allSatisfy({ isPlainTable(p[$0]) }) {
            var again: Int? = nil
            var k2 = q0 + run
            while k2 < limit {
                if !isTable(p[k2]) && !isTable(p[k2 + 1]) && !isTable(p[k2 + 2]) { again = k2; break }
                k2 += 1
            }
            guard let a = again else { return (v(limit - 1), false) }
            f = a; q0 = a + 1
        } else {
            q0 += 1
        }
    }
    // What lies inside: the samples from half a millimetre in.
    let skip = max(1, innerSpan / 3)
    var c = (0.0, 0.0, 0.0), m = 0.0
    for q in (f + skip)..<min(p.count, f + innerSpan) { c.0 += p[q].0; c.1 += p[q].1; c.2 += p[q].2; m += 1 }
    guard m > 0 else { return nil }
    c = (c.0 / m, c.1 / m, c.2 / m)
    // The table next to the edge (it may be in the page's shadow).
    let near = p[max(refSpan - 1, f - 2)]
    guard dist(c, near) >= TrimLimits.minContrast else { return nil }
    // Half-way between the two, along the line from one colour to the other.
    let ax = (c.0 - near.0, c.1 - near.1, c.2 - near.2)
    let aa = ax.0 * ax.0 + ax.1 * ax.1 + ax.2 * ax.2
    func along(_ s: (Double, Double, Double)) -> Double {
        ((s.0 - near.0) * ax.0 + (s.1 - near.1) * ax.1 + (s.2 - near.2) * ax.2) / aa
    }
    var q = max(refSpan, f - 2)
    while q < min(p.count - 1, f + skip) {
        let f0 = along(p[q]), f1 = along(p[q + 1])
        if f0 < 0.5 && f1 >= 0.5 {
            let w = (0.5 - f0) / max(1e-9, f1 - f0)
            return (v(q) - w * step, true)
        }
        q += 1
    }
    return (v(f) + 0.5 * step, true)
}

/// Gives the paper's colour to what is still table just inside the trimmed edge (see
/// `TrimLimits.rimReach`). At each place along a side the picture is read from the
/// trimmed edge inwards; pixels that lie between the paper's colour there and the
/// table's are repainted until one is paper. Print is not on that line of colours, and
/// print that does not touch the edge is never reached.
@discardableResult
func cleanRim(_ image: inout RGB8Image, trim: PageTrim, pixelsPerMeter ppm: Double) -> [Int] {
    let w = image.width, h = image.height
    let reach = TrimLimits.rimReach * ppm
    var painted: [Int] = []
    guard reach >= 1 else { return painted }
    for s in trim.sides where s.table.count == 3 && s.plainShare >= TrimLimits.minPlainShare && s.offsets.count >= 8 {
        let t = (s.table[0], s.table[1], s.table[2])
        let n = s.offsets.count
        // The paper at each station: what lies a millimetre past the reach, where bright.
        var paper = [(Double, Double, Double)?](repeating: nil, count: n)
        var lums: [Double] = []
        image.pixels.withUnsafeBufferPointer { px in
            for j in 0..<n {
                let u = Double(j) * s.spacing, v = s.offset(at: u) - reach - 0.001 * ppm
                var r = 0.0, g = 0.0, b = 0.0, m = 0.0
                for e in -2...2 {
                    let vv = v - Double(e + 2) * 0.00025 * ppm
                    let xi = Int((s.a.x + s.d.x * u + s.n.x * vv).rounded()), yi = Int((s.a.y + s.d.y * u + s.n.y * vv).rounded())
                    guard xi >= 0, yi >= 0, xi < w, yi < h else { continue }
                    let i = (yi * w + xi) * 3
                    r += Double(px[i]); g += Double(px[i + 1]); b += Double(px[i + 2]); m += 1
                }
                if m > 0 { paper[j] = (r / m, g / m, b / m); lums.append((r + g + b) / m) }
            }
        }
        guard lums.count >= 8 else { continue }
        lums.sort()
        let bright = lums[lums.count * 3 / 4]
        var mids: [[Double]] = [[], [], []]
        for case let p? in paper where p.0 + p.1 + p.2 >= 0.9 * bright { mids[0].append(p.0); mids[1].append(p.1); mids[2].append(p.2) }
        guard mids[0].count >= 4 else { continue }
        for c in 0..<3 { mids[c].sort() }
        let usual = (mids[0][mids[0].count / 2], mids[1][mids[1].count / 2], mids[2][mids[2].count / 2])
        // Table and paper must be well apart, or a shadow on the paper would pass for table.
        guard max(abs(usual.0 - t.0), abs(usual.1 - t.1), abs(usual.2 - t.2)) >= 2 * TrimLimits.minContrast else { continue }
        for j in 0..<n {
            if let p = paper[j], p.0 + p.1 + p.2 >= 0.85 * bright { continue }
            paper[j] = usual
        }
        func chroma(_ c: (Double, Double, Double)) -> Double { max(c.0, c.1, c.2) - min(c.0, c.1, c.2) }
        let coloured = chroma(t) >= 25
        let depth = coloured ? reach : min(reach, TrimLimits.rimReachGrey * ppm)
        /// Table: the table's colour or a darker shade of it, with the table's own
        /// colour in it (black print is near a dark shade of brown, but has no brown).
        func isTable(_ c: (Double, Double, Double), _ tables: [(Double, Double, Double)]) -> Bool {
            PaperModel.rimTable(c, tables)
        }
        /// Part table, part paper (the edge's own blur): on the line from the paper's
        /// colour to the table's, a fair way along it.
        func partTable(_ c: (Double, Double, Double), _ p: (Double, Double, Double), _ tables: [(Double, Double, Double)]) -> Bool {
            PaperModel.rimPartTable(c, p, tables)
        }
        // The edge's blur: this many pixels of part table are let by, once.
        let blur = max(2, Int((0.0004 * ppm / 0.7).rounded()))
        image.pixels.withUnsafeMutableBufferPointer { px in
            func read(_ u: Double, _ v: Double) -> Int? {
                let xi = Int((s.a.x + s.d.x * u + s.n.x * v).rounded()), yi = Int((s.a.y + s.d.y * u + s.n.y * v).rounded())
                guard xi >= 0, yi >= 0, xi < w, yi < h else { return nil }
                return (yi * w + xi) * 3
            }
            // First how deep the table runs in at each place along the side, then (wood
            // has grain: one place may stop short where its neighbours go on) the deepest
            // of the places within a millimetre either way, painted as far as no print
            // stands in the way.
            let us = Array(stride(from: 0.0, through: s.length, by: 0.7))
            var stop = [Double](repeating: .infinity, count: us.count)
            var tablesAt = [[(Double, Double, Double)]](repeating: [], count: us.count)
            for (ui, u) in us.enumerated() {
                let j = min(n - 1, Int((u / s.spacing).rounded()))
                guard let p = paper[j] else { continue }
                let edge = s.offset(at: u)
                // The table here: the side's, and what lies just outside the edge.
                var tables = [t]
                if let i = read(u, edge + 0.0015 * ppm) {
                    let c = (Double(px[i]), Double(px[i + 1]), Double(px[i + 2]))
                    if max(abs(c.0 - p.0), abs(c.1 - p.1), abs(c.2 - p.2)) >= 2 * TrimLimits.minContrast, chroma(c) >= 25 || !coloured {
                        tables.append(c)
                    }
                }
                tablesAt[ui] = tables
                var v = edge + 0.7
                var last = -1, soft = 0
                var before: (Double, Double, Double)? = nil
                while v >= edge - depth {
                    defer { v -= 0.7 }
                    guard let i = read(u, v) else { continue }
                    if i == last { continue }
                    last = i
                    let c = (Double(px[i]), Double(px[i + 1]), Double(px[i + 2]))
                    // Table still: its colour, or (wood has grain, and the page's shadow
                    // lies on it) the colour of the table pixel before, a little changed,
                    // while it keeps the table's tint and is well off the paper's colour.
                    var goesOn = false
                    if coloured, soft == 0, let b = before {
                        goesOn = PaperModel.rimTableGoesOn(c, before: b, table: t, paper: p)
                    }
                    if soft == 0, isTable(c, tables) || goesOn {
                        before = c
                    } else if partTable(c, p, tables), soft < blur {
                        soft += 1
                    } else {
                        break
                    }
                    stop[ui] = v
                }
            }
            let win = max(1, Int((0.001 * ppm / 0.7).rounded()))
            for (ui, u) in us.enumerated() {
                let j = min(n - 1, Int((u / s.spacing).rounded()))
                guard let p = paper[j], !tablesAt[ui].isEmpty else { continue }
                var deepest = stop[ui]
                for q in max(0, ui - win)...min(us.count - 1, ui + win) { deepest = min(deepest, stop[q]) }
                guard deepest.isFinite else { continue }
                let edge = s.offset(at: u)
                let pl = p.0 + p.1 + p.2
                var v = edge + 0.7
                var last = -1
                while v >= deepest - 0.35 {
                    defer { v -= 0.7 }
                    guard let i = read(u, v) else { continue }
                    if i == last { continue }
                    last = i
                    let c = (Double(px[i]), Double(px[i + 1]), Double(px[i + 2]))
                    // Beyond this place's own reach only table, part table or paper is
                    // painted: anything else (print) ends it.
                    if v < stop[ui] - 0.35, !isTable(c, tablesAt[ui]), !partTable(c, p, tablesAt[ui]),
                       c.0 + c.1 + c.2 < 0.85 * pl { break }
                    px[i] = UInt8(max(0, min(255, p.0.rounded()))); px[i + 1] = UInt8(max(0, min(255, p.1.rounded())))
                    px[i + 2] = UInt8(max(0, min(255, p.2.rounded())))
                    painted.append(i)
                }
            }
        }
    }
    return painted
}

/// Paints every pixel outside the trimmed page white and returns the page's box
/// (x0, y0, width, height), or nil when nothing is left. The box leaves out the odd tab
/// that sticks out: its left side is where the page begins in all but a twentieth of
/// the rows, and so on round.
func paintOutside(_ image: inout RGB8Image, trim: PageTrim,
                  fill: (UInt8, UInt8, UInt8) = (255, 255, 255)) -> (x: Int, y: Int, width: Int, height: Int)? {
    let w = image.width, h = image.height
    var rowMin = [Int](repeating: w, count: h), rowMax = [Int](repeating: -1, count: h)
    var colMin = [Int](repeating: h, count: w), colMax = [Int](repeating: -1, count: w)
    // The rows run in bands at once. Each band paints its own rows and keeps its own
    // first and last row of paper in each column; the least and the most of those over
    // the bands are what one pass row by row finds.
    let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
    let bands = max(1, min(h / 16, cores * 4))
    var bandColMin = [Int](repeating: h, count: bands * w), bandColMax = [Int](repeating: -1, count: bands * w)
    image.pixels.withUnsafeMutableBufferPointer { px in
        rowMin.withUnsafeMutableBufferPointer { rowMin in
            rowMax.withUnsafeMutableBufferPointer { rowMax in
                bandColMin.withUnsafeMutableBufferPointer { colMin in
                    bandColMax.withUnsafeMutableBufferPointer { colMax in
                        concurrentBands(bands, minBand: 1) { which in
                            for b in which {
                                for y in (b * h / bands)..<((b + 1) * h / bands) {
                                    for x in 0..<w {
                                        if trim.isOutside(Double(x), Double(y)) {
                                            let i = (y * w + x) * 3
                                            px[i] = fill.0; px[i + 1] = fill.1; px[i + 2] = fill.2
                                        } else {
                                            if x < rowMin[y] { rowMin[y] = x }
                                            if x > rowMax[y] { rowMax[y] = x }
                                            if y < colMin[b * w + x] { colMin[b * w + x] = y }
                                            if y > colMax[b * w + x] { colMax[b * w + x] = y }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    for b in 0..<bands {
        for x in 0..<w {
            colMin[x] = min(colMin[x], bandColMin[b * w + x])
            colMax[x] = max(colMax[x], bandColMax[b * w + x])
        }
    }
    func level(_ values: [Int], _ share: Double) -> Int? {
        guard !values.isEmpty else { return nil }
        let v = values.sorted()
        return v[min(v.count - 1, max(0, Int((Double(v.count - 1) * share).rounded())))]
    }
    let rows = (0..<h).filter { rowMax[$0] >= 0 }, cols = (0..<w).filter { colMax[$0] >= 0 }
    // With paper kept past the outline (a curled corner) nothing is left out as a tab.
    let lowShare = trim.sides.contains { !$0.overhang.isEmpty } ? 0.0 : 0.05
    guard let x0 = level(rows.map { rowMin[$0] }, lowShare), let x1 = level(rows.map { rowMax[$0] }, 1 - lowShare),
          let y0 = level(cols.map { colMin[$0] }, lowShare), let y1 = level(cols.map { colMax[$0] }, 1 - lowShare),
          x1 > x0, y1 > y0 else { return nil }
    return (x0, y0, x1 - x0 + 1, y1 - y0 + 1)
}

extension RGB8Image {
    /// The part of the picture from (x, y), `width` by `height`.
    func cropped(x: Int, y: Int, width cw: Int, height ch: Int) -> RGB8Image {
        var out = RGB8Image(width: cw, height: ch)
        for row in 0..<ch {
            let src = ((y + row) * width + x) * 3
            out.pixels.replaceSubrange((row * cw * 3)..<((row + 1) * cw * 3), with: pixels[src..<(src + cw * 3)])
        }
        return out
    }

    /// The picture stretched or squeezed to another size. Each new pixel is the mean of
    /// the old picture over its own footprint (a box filter, which is bilinear in effect
    /// for the few percent this is used for).
    func resampled(width nw: Int, height nh: Int) -> RGB8Image {
        guard nw > 0, nh > 0, width > 0, height > 0, nw != width || nh != height else { return self }
        // Along x first, then along y: weights of at most three old pixels per new one.
        func taps(_ n: Int, _ old: Int) -> [[(Int, Double)]] {
            let r = Double(old) / Double(n)
            return (0..<n).map { i in
                let lo = Double(i) * r, hi = Double(i + 1) * r
                var t: [(Int, Double)] = []
                if r >= 1 {
                    var q = Int(lo)
                    while Double(q) < hi && q < old {
                        let cover = min(hi, Double(q + 1)) - max(lo, Double(q))
                        if cover > 1e-9 { t.append((q, cover / r)) }
                        q += 1
                    }
                } else {
                    // Enlarging: between the two nearest old pixel centres.
                    let c = (lo + hi) / 2 - 0.5
                    let q = Int(c.rounded(.down)), f = c - Double(q)
                    let q0 = max(0, min(old - 1, q)), q1 = max(0, min(old - 1, q + 1))
                    t = [(q0, 1 - f), (q1, f)]
                }
                return t
            }
        }
        let tx = taps(nw, width), ty = taps(nh, height)
        var mid = [Float](repeating: 0, count: nw * height * 3)
        pixels.withUnsafeBufferPointer { src in
            for y in 0..<height {
                for x in 0..<nw {
                    var r = 0.0, g = 0.0, b = 0.0
                    for (q, wt) in tx[x] {
                        let i = (y * width + q) * 3
                        r += Double(src[i]) * wt; g += Double(src[i + 1]) * wt; b += Double(src[i + 2]) * wt
                    }
                    let o = (y * nw + x) * 3
                    mid[o] = Float(r); mid[o + 1] = Float(g); mid[o + 2] = Float(b)
                }
            }
        }
        var out = RGB8Image(width: nw, height: nh)
        out.pixels.withUnsafeMutableBufferPointer { dst in
            for y in 0..<nh {
                for x in 0..<nw {
                    var r = 0.0, g = 0.0, b = 0.0
                    for (q, wt) in ty[y] {
                        let i = (q * nw + x) * 3
                        r += Double(mid[i]) * wt; g += Double(mid[i + 1]) * wt; b += Double(mid[i + 2]) * wt
                    }
                    let o = (y * nw + x) * 3
                    dst[o] = UInt8(max(0, min(255, r.rounded())))
                    dst[o + 1] = UInt8(max(0, min(255, g.rounded())))
                    dst[o + 2] = UInt8(max(0, min(255, b.rounded())))
                }
            }
        }
        return out
    }
}

/// A projective map (3 × 3, row by row) applied to a point.
func applyHomography(_ h: [Double], _ x: Double, _ y: Double) -> (x: Double, y: Double) {
    let w = h[6] * x + h[7] * y + h[8]
    guard abs(w) > 1e-12 else { return (x, y) }
    return ((h[0] * x + h[1] * y + h[2]) / w, (h[3] * x + h[4] * y + h[5]) / w)
}

/// The projective map that carries four points to four others, or nil when they are
/// degenerate.
func homography(from a: [Vec2], to b: [Vec2]) -> [Double]? {
    guard a.count == 4, b.count == 4 else { return nil }
    var m = [[Double]](repeating: [Double](repeating: 0, count: 9), count: 8)
    for i in 0..<4 {
        let x = a[i].x, y = a[i].y, u = b[i].x, v = b[i].y
        m[2 * i] = [x, y, 1, 0, 0, 0, -u * x, -u * y, u]
        m[2 * i + 1] = [0, 0, 0, x, y, 1, -v * x, -v * y, v]
    }
    for c in 0..<8 {
        var best = c
        for r in (c + 1)..<8 where abs(m[r][c]) > abs(m[best][c]) { best = r }
        guard abs(m[best][c]) > 1e-10 else { return nil }
        m.swapAt(c, best)
        for r in 0..<8 where r != c {
            let f = m[r][c] / m[c][c]
            if f != 0 { for k in c..<9 { m[r][k] -= f * m[c][k] } }
        }
    }
    return (0..<8).map { m[$0][8] / m[$0][$0] } + [1]
}

/// The inverse of a 3 × 3 map.
func invert3(_ h: [Double]) -> [Double]? {
    let a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], i = h[7], j = h[8]
    let det = a * (e * j - f * i) - b * (d * j - f * g) + c * (d * i - e * g)
    guard abs(det) > 1e-18 else { return nil }
    return [(e * j - f * i) / det, (c * i - b * j) / det, (b * f - c * e) / det,
            (f * g - d * j) / det, (a * j - c * g) / det, (c * d - a * f) / det,
            (d * i - e * g) / det, (b * g - a * i) / det, (a * e - b * d) / det]
}

extension RGB8Image {
    /// A new picture, `width` by `height`, each of whose pixels is read from this one at
    /// the place `toSource` sends it to (between the four nearest pixels). White (or
    /// `fill`) where that falls outside this picture. With `shift`, each pixel is first moved
    /// by it (EdgeStraighten.swift): the sides' wander is taken out in the same resample.
    func warped(width nw: Int, height nh: Int, toSource h: [Double], shift: EdgeShiftField? = nil,
                fill: (UInt8, UInt8, UInt8) = (255, 255, 255)) -> RGB8Image {
        let blank = [Double(fill.0), Double(fill.1), Double(fill.2)]
        var out = RGB8Image(width: nw, height: nh)
        let w = width, hh = height
        pixels.withUnsafeBufferPointer { src in
            out.pixels.withUnsafeMutableBufferPointer { dst in
                // Each row is worked out alone and written to its own pixels: the rows run
                // in bands at once, and the picture is the same, bit for bit.
                concurrentBands(nh) { rows in
                    for y in rows {
                        for x in 0..<nw {
                            var qx = Double(x), qy = Double(y)
                            if let f = shift { let q = f.source(qx, qy); qx = q.x; qy = q.y }
                            let p = applyHomography(h, qx, qy)
                            let o = (y * nw + x) * 3
                            guard p.x > -1, p.y > -1, p.x < Double(w), p.y < Double(hh) else {
                                dst[o] = fill.0; dst[o + 1] = fill.1; dst[o + 2] = fill.2
                                continue
                            }
                            let fx = p.x.rounded(.down), fy = p.y.rounded(.down)
                            let ax = p.x - fx, ay = p.y - fy
                            let x0 = Int(fx), y0 = Int(fy)
                            for c in 0..<3 {
                                func at(_ xi: Int, _ yi: Int) -> Double {
                                    guard xi >= 0, yi >= 0, xi < w, yi < hh else { return blank[c] }
                                    return Double(src[(yi * w + xi) * 3 + c])
                                }
                                let v = (at(x0, y0) * (1 - ax) + at(x0 + 1, y0) * ax) * (1 - ay)
                                    + (at(x0, y0 + 1) * (1 - ax) + at(x0 + 1, y0 + 1) * ax) * ay
                                dst[o + c] = UInt8(max(0, min(255, v.rounded())))
                            }
                        }
                    }
                }
            }
        }
        return out
    }
}

extension PageTrim {
    /// A straight line laid along each trimmed side, and the four corners where the
    /// lines meet, in the order of the sides. A line takes the side's lean from the
    /// middle of its readings (a tab or a notch does not turn it) and stands far enough
    /// out to hold nine tenths of them, so little paper falls outside it.
    func fittedQuad() -> [Vec2]? {
        guard sides.count == 4 else { return nil }
        var lines: [(p: Vec2, d: Vec2)] = []
        for s in sides {
            let offsets = s.offsets
            let n = offsets.count
            var slope = 0.0, level = offsets.first ?? 0
            if n >= 12 {
                // Leave out the ends, where the next side's edge is read.
                let lo = n / 20, hi = n - 1 - n / 20
                let gap = (hi - lo) / 2
                // Where paper bows out past the side (a curled-up corner) the side itself
                // is read from the stations without it, at their middle level: the bulge
                // is kept by a larger picture, not by moving the page's side.
                var straight: [Int] = []
                if s.overhang.count == n {
                    // The bulge's foot, where it tapers back to the side, belongs to it.
                    var bulge = (0..<n).map { s.overhang[$0] > offsets[$0] }
                    let e = (0..<n).map { max(s.overhang[$0], offsets[$0]) }
                    let fall = 0.05 * s.spacing
                    for j in 1..<n where bulge[j - 1] && !bulge[j] && e[j - 1] - e[j] > fall { bulge[j] = true }
                    for j in stride(from: n - 2, through: 0, by: -1) where bulge[j + 1] && !bulge[j] && e[j + 1] - e[j] > fall { bulge[j] = true }
                    straight = (lo...hi).filter { !bulge[$0] }
                }
                if straight.count >= max(6, (hi - lo + 1) / 4) {
                    let g = straight.count / 2
                    var slopes: [Double] = []
                    for q in 0..<(straight.count - g) {
                        let j0 = straight[q], j1 = straight[q + g]
                        slopes.append((offsets[j1] - offsets[j0]) / (Double(j1 - j0) * s.spacing))
                    }
                    slopes.sort()
                    slope = slopes[slopes.count / 2]
                    var rest = straight.map { offsets[$0] - slope * Double($0) * s.spacing }
                    rest.sort()
                    level = rest[rest.count / 2]
                } else {
                    var slopes: [Double] = []
                    for j in lo...(hi - gap) { slopes.append((offsets[j + gap] - offsets[j]) / (Double(gap) * s.spacing)) }
                    slopes.sort()
                    slope = slopes[slopes.count / 2]
                    var rest = (lo...hi).map { offsets[$0] - slope * Double($0) * s.spacing }
                    rest.sort()
                    level = rest[min(rest.count - 1, Int(Double(rest.count - 1) * 0.9))]
                }
            }
            // The line: a + d·u + n·(level + slope·u).
            let p = Vec2(s.a.x + s.n.x * level, s.a.y + s.n.y * level)
            let dx = s.d.x + s.n.x * slope, dy = s.d.y + s.n.y * slope
            let l = (dx * dx + dy * dy).squareRoot()
            lines.append((p, Vec2(dx / l, dy / l)))
        }
        var out: [Vec2] = []
        for i in 0..<4 {
            let l0 = lines[(i + 3) % 4], l1 = lines[i]
            let den = l0.d.x * l1.d.y - l0.d.y * l1.d.x
            guard abs(den) > 1e-6 else { return nil }
            let t = ((l1.p.x - l0.p.x) * l1.d.y - (l1.p.y - l0.p.y) * l1.d.x) / den
            out.append(Vec2(l0.p.x + l0.d.x * t, l0.p.y + l0.d.y * t))
        }
        return out
    }
}

extension PageTrim {
    /// How far each side of `q` (the fitted quad) leans from the direction the four sides name between them,
    /// degrees: each side is turned back by a quarter turn for every side before it, and the middle one of the four,
    /// counted by length (a long side says more than a short one), is the rectangle's own direction.
    static func sideLeans(_ q: [Vec2]) -> [Double] {
        guard q.count == 4 else { return [] }
        var area = 0.0
        for i in 0..<4 { let a = q[i], b = q[(i + 1) % 4]; area += a.x * b.y - b.x * a.y }
        let turn = area >= 0 ? 90.0 : -90.0
        var lean: [Double] = [], length: [Double] = []
        var first = 0.0
        for i in 0..<4 {
            let a = q[i], b = q[(i + 1) % 4]
            let angle = Maths.atan2(b.y - a.y, b.x - a.x) * 180 / .pi - Double(i) * turn
            if i == 0 { first = angle }
            var d = (angle - first).truncatingRemainder(dividingBy: 360)
            if d > 180 { d -= 360 } else if d <= -180 { d += 360 }
            lean.append(d)
            length.append(((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot())
        }
        let order = (0..<4).sorted { lean[$0] < lean[$1] }
        let half = length.reduce(0, +) / 2
        var run = 0.0, middle = lean[order[3]]
        for i in order {
            run += length[i]
            if run >= half { middle = lean[i]; break }
        }
        return lean.map { $0 - middle }
    }

    /// The quad the page is squared by. A side of `q` that leans further from the rectangle's direction than the
    /// unrolling can leave it (`sideLeanTheUnrollingLeavesDeg`) is a torn or cut end, not a side of the rectangle:
    /// pulling its corners square would turn the print beside it. In its place stands a line square to the other
    /// sides, far enough out to hold all of that side's paper. `laid` names such sides.
    /// `wholeSheet`: the sheet is the size of a common paper, so all four of its sides are the paper's and none was
    /// torn; however a side leans, it is the unrolling's.
    func quadOfTheRectangle(_ q: [Vec2], wholeSheet: Bool = false) -> (quad: [Vec2], laid: [Bool], leans: [Double]) {
        let leans = PageTrim.sideLeans(q)
        guard sides.count == 4, leans.count == 4, !wholeSheet else { return (q, [false, false, false, false], leans) }
        let laid = leans.map { abs($0) > TrimLimits.sideLeanTheUnrollingLeavesDeg }
        guard laid.contains(true), laid.contains(false) else { return (q, [false, false, false, false], leans) }
        var lines: [(p: Vec2, d: Vec2)] = []
        for i in 0..<4 {
            let a = q[i], b = q[(i + 1) % 4]
            let l = max(1e-9, ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot())
            var d = Vec2((b.x - a.x) / l, (b.y - a.y) / l)
            var p = a
            if laid[i] {
                // Turned back onto the rectangle's direction, about the side's middle ...
                let back = -leans[i] * .pi / 180
                let c = Maths.cos(back), sn = Maths.sin(back)
                d = Vec2(d.x * c - d.y * sn, d.x * sn + d.y * c)
                let s = sides[i]
                var n = Vec2(-d.y, d.x)
                if n.x * s.n.x + n.y * s.n.y < 0 { n = Vec2(-n.x, -n.y) }
                // ... and out to its furthest paper: the further of its own two corners, and any station beyond that
                // (the stations at the ends are left out: there the next side's edge is read).
                let count = s.offsets.count
                var most = max((a.x * n.x + a.y * n.y), (b.x * n.x + b.y * n.y))
                if count >= 12 {
                    for j in (count / 20)...(count - 1 - count / 20) {
                        let u = Double(j) * s.spacing, e = s.offsets[j]
                        most = max(most, (s.a.x + s.d.x * u + s.n.x * e) * n.x + (s.a.y + s.d.y * u + s.n.y * e) * n.y)
                    }
                }
                let mid = Vec2((a.x + b.x) / 2, (a.y + b.y) / 2)
                let lift = most - (mid.x * n.x + mid.y * n.y)
                p = Vec2(mid.x + n.x * lift, mid.y + n.y * lift)
            }
            lines.append((p, d))
        }
        var out: [Vec2] = []
        for i in 0..<4 {
            let l0 = lines[(i + 3) % 4], l1 = lines[i]
            let den = l0.d.x * l1.d.y - l0.d.y * l1.d.x
            guard abs(den) > 1e-6 else { return (q, [false, false, false, false], leans) }
            let t = ((l1.p.x - l0.p.x) * l1.d.y - (l1.p.y - l0.p.y) * l1.d.x) / den
            out.append(Vec2(l0.p.x + l0.d.x * t, l0.p.y + l0.d.y * t))
        }
        return (out, laid, leans)
    }
}

/// What `finishPagePicture` did.
struct PageFinish {
    var shading: ShadingReport?
    /// Why the light was left as it is, when it was to be evened and was not.
    var shadingDeclined: String?
    /// Stations that saw the paper's edge, and stations in all, over the four sides.
    var edgeStations = 0
    var stations = 0
    /// The picture's stretch to the paper's size, along x and along y. Nil when not scaled.
    var scale: (x: Double, y: Double)?
    /// Set when the page was made a true rectangle: how far its worst corner was from a
    /// right angle (degrees) and its worst pair of opposite sides from equal (percent).
    var squared: (angle: Double, sides: Double)?
    /// With `squared`: how far each side of the trimmed page leaned from the rectangle's direction, degrees, and
    /// which of them were not taken for sides of the rectangle (a torn or cut end), in the order of the trim's sides.
    var sideLeans: [Double] = []
    var sidesNotOfTheRectangle: [Bool] = []
    /// The same for the finished picture's sides, in the order of `EdgePaintReport.sides`: top, bottom, left, right.
    var pictureSidesNotOfTheRectangle: [Bool] = []
    /// Paper kept past the outline's straight sides (a curled-up corner): the number of
    /// sides, and the farthest it stands out, meters. Zero when there is none.
    var overhangSides = 0
    var overhangMost = 0.0
    /// What the straightening of the sides did; nil when it was not asked for.
    var straightened: EdgeStraightenReport?
    var notes: [String] = []
}

/// Steps 2 to 4 of this file's header on the working picture: finds the paper's edge,
/// evens the light, paints the outside white, crops, and makes the picture the paper's
/// size. `image` and `layout` come back as the finished picture and its layout.
/// `corners` are the outline's corners on the flat sheet (s, t); `creaseS` the creases. `paperNamed`: the net saw all
/// four sides of the paper and knew the size by them.
func finishPagePicture(_ image: inout RGB8Image, layout: inout FlattenLayout, corners: [Vec2], creaseS: [Double],
                       trimOptions: TrimOptions, shading: ShadingOptions?, paper: (short: Double, long: Double)?, square: Bool = true,
                       straighten: EdgeStraightenOptions? = nil,
                       background: (UInt8, UInt8, UInt8)? = nil, snapMost: Double = 0.04, paperNamed: Bool = false) -> PageFinish {
    var done = PageFinish()
    if straighten != nil {
        var r = EdgeStraightenReport()
        r.why = "the page was not squared"
        done.straightened = r
    }
    let work = layout
    func px(_ s: Double, _ t: Double) -> Vec2 { let p = work.pixel(s: s, t: t); return Vec2(p.x, p.y) }
    let quad = corners.map { px($0.x, $0.y) }
    // Three steps in this order: the paper's edge found and the table's rim cleaned, the
    // light evened, then the outside painted and the picture cropped, squared and sized.
    let found = findTrimAndCleanRim(&image, work: work, quad: quad, trimOptions: trimOptions,
                                    straighten: straighten, background: background,
                                    done: &done)
    if let so = shading {
        var why: String?
        done.shading = shadePage(&image, work: work, quad: quad, creaseS: creaseS, options: so, applyBeyond: found.beyond,
                                 declined: { why = $0 })
        done.shadingDeclined = done.shading == nil ? (why ?? "") : nil
    }
    guard let t = found.trim else { return done }
    paintAndSquarePage(&image, layout: &layout, work: work, trim: t, found: found, trimOptions: trimOptions,
                       shading: shading, paper: paper, square: square,
                       straighten: straighten, snapMost: snapMost, paperNamed: paperNamed, done: &done)
    return done
}

/// What the first step of `finishPagePicture` found, for the steps after it.
private struct TrimFound {
    var trim: PageTrim?
    /// The outline runs off the photo (asked before the light is evened).
    var offPhoto: Bool
    /// How far past the outline the light is evened, pixels.
    var beyond: Double
    /// Offsets of the rim's pixels the cleaning gave the paper's colour.
    var rim: [Int]
    /// What other than paper lies just inside the edge, per side.
    var tableInside: [[Bool]]
}

/// Step one of `finishPagePicture`: finds the paper's edge, notes the overhang, and cleans
/// the last of the table along the edge (`cleanRim`, then `clearEdgeScraps`). Moved whole
/// out of it, in the same order.
private func findTrimAndCleanRim(_ image: inout RGB8Image, work: FlattenLayout, quad: [Vec2],
                                 trimOptions: TrimOptions, straighten: EdgeStraightenOptions?,
                                 background: (UInt8, UInt8, UInt8)?, done: inout PageFinish) -> TrimFound {
    var trim = findPageTrim(image, page: quad, pixelsPerMeter: work.pixelsPerMeter, options: trimOptions)
    if trim == nil, let straight = findPageTrim(image, page: quad, pixelsPerMeter: work.pixelsPerMeter, options: {
        var o = trimOptions; o.minValidShare = 2; return o }()) {
        trim = straight
    }
    if let t = trim {
        done.edgeStations = t.sides.reduce(0) { $0 + $1.found }
        done.stations = t.sides.reduce(0) { $0 + $1.offsets.count }
        if ProcessInfo.processInfo.environment["FLATSCAN_EDGE_VERBOSE"] != nil {
            let mm = 1000 / work.pixelsPerMeter
            for (i, s) in t.sides.enumerated() {
                let line = stride(from: 0, to: s.offsets.count, by: 5).map { String(format: "%.1f", s.offsets[$0] * mm) }
                done.notes.append("DBG trim side \(i) from (\(Int(s.a.x)),\(Int(s.a.y))) n (\(String(format: "%.2f,%.2f", s.n.x, s.n.y))) found \(s.found)/\(s.offsets.count) plain \(String(format: "%.2f", s.plainShare)), mm every 5: " + line.joined(separator: " "))
            }
        }
    }
    // Asked before the light is evened: that step changes what lies outside the page.
    var offPhoto = false
    var tableInside: [[Bool]] = []
    if straighten != nil, let t = trim, let b = background {
        offPhoto = outlineRunsOffPhoto(image, trim: t, background: b, pixelsPerMeter: work.pixelsPerMeter,
                                       share: EdgeStraightenLimits.offPhotoShare)
    }
    var beyond = TrimLimits.reachOut * work.pixelsPerMeter
    if let t = trim {
        for s in t.sides where !s.overhang.isEmpty {
            done.overhangSides += 1
            done.overhangMost = max(done.overhangMost, s.overhangMost / work.pixelsPerMeter)
            beyond = max(beyond, (s.overhang.max() ?? 0) + 1)
        }
    }
    // The last of the table along the paper's edge, before the light is evened.
    // It is given the paper's colour there, so that the light is evened as over paper,
    // and the fill's colour afterwards.
    var rim: [Int] = []
    let before = image
    if let t = trim { rim = cleanRim(&image, trim: t, pixelsPerMeter: work.pixelsPerMeter) }
    // What other than paper the rim's cleaning left just inside the edge, before the
    // light is evened.
    if straighten != nil, let t = trim {
        tableInside = notPaperInsideEdge(image, trim: t, look: EdgeStraightenLimits.tableLook * work.pixelsPerMeter, rim: EdgeStraightenLimits.rim * work.pixelsPerMeter,
                                         pixelsPerMeter: work.pixelsPerMeter)
    }
    // What the cleaning left of the table, stripes and specks and what lies in shadow. After the
    // question above, so that the sides are laid as they were.
    if let t = trim {
        rim += clearEdgeScraps(&image, before: before, trim: t, rim: rim, background: background,
                               reachIn: trimOptions.reachIn, pixelsPerMeter: work.pixelsPerMeter)
    }
    return TrimFound(trim: trim, offPhoto: offPhoto, beyond: beyond, rim: rim, tableInside: tableInside)
}

/// Step two: evens the light over the page; the caller notes the report in `PageFinish.shading`.
/// Moved whole out of `finishPagePicture`.
private func shadePage(_ image: inout RGB8Image, work: FlattenLayout, quad: [Vec2], creaseS: [Double],
                       options so: ShadingOptions, applyBeyond beyond: Double,
                       declined: ((String) -> Void)? = nil) -> ShadingReport? {
    func px(_ s: Double, _ t: Double) -> Vec2 { let p = work.pixel(s: s, t: t); return Vec2(p.x, p.y) }
        let folds = creaseS.map { (px($0, 0), px($0, 0.1)) }
    return evenShading(&image, page: quad, creases: folds, pixelsPerMeter: work.pixelsPerMeter,
                       options: so, applyBeyond: beyond, declined: declined)
}

/// Step three: paints what lies outside the paper, crops, makes the page a true rectangle
/// and the paper's size, and straightens its sides in the same resample. `image` and
/// `layout` come back as the finished picture and its layout. Moved whole out of
/// `finishPagePicture`.
private func paintAndSquarePage(_ image: inout RGB8Image, layout: inout FlattenLayout, work: FlattenLayout,
                                trim t: PageTrim, found: TrimFound, trimOptions: TrimOptions,
                                shading: ShadingOptions?, paper: (short: Double, long: Double)?, square: Bool,
                                straighten: EdgeStraightenOptions?, snapMost: Double, paperNamed: Bool, done: inout PageFinish) {
    let rim = found.rim, offPhoto = found.offPhoto, tableInside = found.tableInside
    // What lies outside the paper is given the paper's own white, so that the picture
    // is one clean sheet to its corners: the evened white, or the paper's as it is.
    var fill: (UInt8, UInt8, UInt8) = (255, 255, 255)
    if trimOptions.paperFill, done.shading != nil {
        let v = UInt8(max(0, min(255, ShadingLimits.paperWhite.rounded())))
        fill = (v, v, v)
    } else if trimOptions.paperFill, let c = paperColour(image, trim: t) {
        fill = c
    }
    for i in rim { image.pixels[i] = fill.0; image.pixels[i + 1] = fill.1; image.pixels[i + 2] = fill.2 }
    let box = paintOutside(&image, trim: t, fill: fill)
    // A true rectangle: the four corners of the trimmed page go to the corners of the
    // picture, in one resample that also makes it the paper's size.
    if square, let fitted = t.fittedQuad() {
        let rectangle = t.quadOfTheRectangle(fitted, wholeSheet: paper != nil)
        let q = rectangle.quad
        func len(_ i: Int) -> Double { let a = q[i], b = q[(i + 1) % 4]; return ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot() }
        let l = (0..<4).map(len)
        var angle = 0.0
        for i in 0..<4 {
            let a = q[(i + 3) % 4], b = q[i], c = q[(i + 1) % 4]
            let ux = a.x - b.x, uy = a.y - b.y, vx = c.x - b.x, vy = c.y - b.y
            let cosine = (ux * vx + uy * vy) / max(1e-9, (ux * ux + uy * uy).squareRoot() * (vx * vx + vy * vy).squareRoot())
            angle = max(angle, abs(Maths.acos(max(-1, min(1, cosine))) * 180 / .pi - 90))
        }
        let m0 = (l[0] + l[2]) / 2, m1 = (l[1] + l[3]) / 2
        let uneven = max(abs(l[0] - l[2]) / m0, abs(l[1] - l[3]) / m1) * 100
        // Side 0 lies along x when it runs more across than down.
        let across0 = abs(q[1].x - q[0].x) >= abs(q[1].y - q[0].y)
        let mw = across0 ? m0 : m1, mh = across0 ? m1 : m0
        var tw = Int(mw.rounded()), th = Int(mh.rounded())
        var scale: (x: Double, y: Double)?
        if let p = paper {
            let ppm = work.pixelsPerMeter
            let wide = mw >= mh
            let pw = ((wide ? p.long : p.short) * ppm).rounded(), ph = ((wide ? p.short : p.long) * ppm).rounded()
            if pw > 0, ph > 0 {
                let verdict = paperSnap(across: pw / mw, down: ph / mh, paper: p, most: snapMost,
                                        sidesDiffer: paperNamed ? uneven / 100 : 0)
                if verdict.snap {
                    tw = Int(pw); th = Int(ph)
                    scale = (pw / mw, ph / mh)
                } else if let why = verdict.why { done.notes.append(why) }
            }
        }
        // Not a page this far from square: leave it to the plain crop below.
        if angle <= 10, uneven <= 15, tw > 1, th > 1 {
            // The picture's corners (the outer edges of its corner pixels), in the
            // order and from the start that moves the page's corners least.
            let W = Double(tw) - 0.5, H = Double(th) - 0.5
            let cx = q.reduce(0) { $0 + $1.x } / 4, cy = q.reduce(0) { $0 + $1.y } / 4
            var best: [Vec2]?, bestCost = Double.infinity
            for ring in [[Vec2(-0.5, -0.5), Vec2(W, -0.5), Vec2(W, H), Vec2(-0.5, H)],
                         [Vec2(-0.5, -0.5), Vec2(-0.5, H), Vec2(W, H), Vec2(W, -0.5)]] {
                for start in 0..<4 {
                    let to = (0..<4).map { ring[($0 + start) % 4] }
                    var cost = 0.0
                    for i in 0..<4 {
                        let dx = (q[i].x - cx) - (to[i].x - (W - 0.5) / 2), dy = (q[i].y - cy) - (to[i].y - (H - 0.5) / 2)
                        cost += dx * dx + dy * dy
                    }
                    if cost < bestCost { bestCost = cost; best = to }
                }
            }
            if let to = best, var h = homography(from: q, to: to), var back = invert3(h) {
                // Paper kept past a side (a curled-up corner) falls outside the page's
                // rectangle: the picture is made that much larger on that side, so the
                // page keeps its size and nothing printed is cut off.
                var x0 = -0.5, y0 = -0.5, x1 = W, y1 = H
                for s in t.sides where s.overhang.count == s.offsets.count {
                    for j in 0..<s.offsets.count {
                        let u = Double(j) * s.spacing, e = max(s.overhang[j], s.offsets[j])
                        let p = applyHomography(h, s.a.x + s.d.x * u + s.n.x * e, s.a.y + s.d.y * u + s.n.y * e)
                        x0 = min(x0, p.x); y0 = min(y0, p.y); x1 = max(x1, p.x); y1 = max(y1, p.y)
                    }
                }
                let most = 0.06 * work.pixelsPerMeter
                let padL = Int(min(most, (-0.5 - x0).rounded(.up))), padT = Int(min(most, (-0.5 - y0).rounded(.up)))
                let padR = Int(min(most, (x1 - W).rounded(.up))), padB = Int(min(most, (y1 - H).rounded(.up)))
                if padL > 0 || padT > 0 {
                    let dx = Double(max(0, padL)), dy = Double(max(0, padT))
                    h = [h[0] + dx * h[6], h[1] + dx * h[7], h[2] + dx * h[8],
                         h[3] + dy * h[6], h[4] + dy * h[7], h[5] + dy * h[8], h[6], h[7], h[8]]
                    if let b2 = invert3(h) { back = b2 }
                }
                tw += max(0, padL) + max(0, padR); th += max(0, padT) + max(0, padB)
                // The sides made straight in the same resample (EdgeStraighten.swift).
                var shift: EdgeShiftField?
                if let so = straighten {
                    if offPhoto {
                        var r = EdgeStraightenReport()
                        r.why = "the photo ends at the page's outline: the sheet is not seen whole"
                        done.straightened = r
                    } else {
                        let px = Double(max(0, padL)), py = Double(max(0, padT))
                        let plan = planEdgeStraightening(trim: t, toPicture: h, corners: to.map { Vec2($0.x + px, $0.y + py) },
                                                         pixelsPerMeter: work.pixelsPerMeter, tableInside: tableInside,
                                                         image: image, notOfTheRectangle: rectangle.laid, options: so)
                        shift = plan.field
                        done.straightened = plan.report
                    }
                }
                image = image.warped(width: tw, height: th, toSource: back, shift: shift, fill: fill)
                layout = work
                layout.warp = h; layout.unwarp = back
                layout.width = tw; layout.height = th
                done.scale = scale
                done.squared = (angle, uneven)
                done.sideLeans = rectangle.leans
                done.sidesNotOfTheRectangle = rectangle.laid
                var ofPicture = [false, false, false, false]
                for i in 0..<4 where rectangle.laid[i] {
                    let a = to[i], b = to[(i + 1) % 4]
                    if a.y == b.y { ofPicture[a.y < H / 2 ? 0 : 1] = true } else { ofPicture[a.x < W / 2 ? 2 : 3] = true }
                }
                done.pictureSidesNotOfTheRectangle = ofPicture
                return
            }
        }
    }
    if let b = box, b.width > 1, b.height > 1 {
        image = image.cropped(x: b.x, y: b.y, width: b.width, height: b.height)
        layout = work.cropped(x: b.x, y: b.y, width: b.width, height: b.height)
    }
    // The paper's size.
    if let p = paper {
        let ppm = layout.pixelsPerMeter
        let wide = image.width >= image.height
        let tw = Int(((wide ? p.long : p.short) * ppm).rounded()), th = Int(((wide ? p.short : p.long) * ppm).rounded())
        let fx = Double(tw) / Double(image.width), fy = Double(th) / Double(image.height)
        let verdict = tw > 0 && th > 0 ? paperSnap(across: fx, down: fy, paper: p, most: snapMost) : (snap: false, why: nil)
        if !verdict.snap, let why = verdict.why { done.notes.append(why) }
        if verdict.snap {
            image = image.resampled(width: tw, height: th)
            layout.xScale = fx; layout.yScale = fy
            layout.width = tw; layout.height = th
            done.scale = (fx, fy)
        }
    }
}

/// Whether a measured page may be stretched to a paper size, given the factors that would
/// do it across and down.
///
/// The stretch exists to take out the depth sensor's bias, which makes a whole page read
/// a few percent large or small, the same both ways. So it must be small and even. A page
/// that needs more, or needs it one way only, is not that paper as measured: its outline
/// is wrong, or part of it is missing, and a stretch would hide that. Half of a larger
/// common size (one panel of a sheet folded in two has just that shape) must fit closer
/// still. When the answer is no, `why` says so in plain words.
///
/// `sidesDiffer` is for a sheet whose paper its four seen sides named (`paperNamedBySides`): by how much its opposite
/// sides still differ, as a share. A length that is the mean of two such sides is unsure by half of that, so the two
/// ways may be that much further apart.
func paperSnap(across fx: Double, down fy: Double, paper: (short: Double, long: Double),
               most: Double = 0.04, apart: Double = 0.015, sidesDiffer: Double = 0) -> (snap: Bool, why: String?) {
    var most = most, apart = apart + sidesDiffer / 2
    var half = false
    // Smaller than the everyday sheets (A4, Letter), and half of one.
    if paper.short * paper.long < 0.04 {
        for q in standardPaperSizes where abs(q.short / paper.long - 1) < 0.03 && abs(q.long / (2 * paper.short) - 1) < 0.03 {
            half = true
        }
    }
    if half { most = 0.025; apart = 0.01 }
    let size = String(format: "%.0f × %.0f mm", paper.short * 1000, paper.long * 1000)
    let kind = half ? " (half of an everyday sheet, as one panel of a folded sheet is, so it must fit closely)" : ""
    if abs(fx - 1) > most || abs(fy - 1) > most {
        return (false, String(format: "not stretched to %@%@: that would take %.1f%% across and %.1f%% down, more than depth error explains (%.1f%%)",
                              size, kind, (fx - 1) * 100, (fy - 1) * 100, most * 100))
    }
    if abs(fx - fy) > apart {
        return (false, String(format: "not stretched to %@%@: the two sides disagree (%.1f%% across, %.1f%% down), so the outline, not the scale, is off",
                              size, kind, (fx - 1) * 100, (fy - 1) * 100))
    }
    return (true, nil)
}
