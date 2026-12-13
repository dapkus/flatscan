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
    /// Table shown round the outline's box in the working picture, meters.
    public var workMargin = 0.010
    /// How far outside the outline's side the paper's edge may be found, meters.
    public var reachOut = 0.008
    /// How far inside.
    public var reachIn = 0.012
    /// Distance between stations along a side, and between samples across it, meters.
    public var station = 0.001
    public var sample = 0.00025
    /// A sample is the table's when it is within this of the table's colour (levels,
    /// largest channel difference), or a darker shade of it (the page's own shadow).
    public var tableTolerance = 20.0
    /// What lies inside the edge must differ from the table by this at least.
    public var minContrast = 30.0
    /// Stations over which the edge's place is smoothed (a median, so a kink stays).
    public var smoothStations = 7
    /// A run of stations with no clear edge this long or shorter takes the edge's place
    /// from the stations either side, even inside the straight side.
    public var bridgeStations = 15
    /// The edge is taken this far inside the half-way point of the step, so that pixels
    /// that are part table do not stay, meters.
    public var inset = 0.0003
    /// A side with fewer stations than this share showing a clear step is left straight.
    public var minValidShare = 0.75
    /// A side is followed only when at least this share of what lies outside it is one
    /// plain colour (the table), give or take its shade.
    public var minPlainShare = 0.6
    public init() {}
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

    func offset(at u: Double) -> Double {
        guard !offsets.isEmpty else { return 0 }
        let f = u / spacing
        if f <= 0 { return offsets[0] }
        if f >= Double(offsets.count - 1) { return offsets[offsets.count - 1] }
        let i = Int(f), w = f - Double(i)
        return offsets[i] * (1 - w) + offsets[i + 1] * w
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

    /// The outline with each side pushed out to the farthest its edge was found: a
    /// four-sided figure that holds all the paper.
    func outerQuad() -> [Vec2] {
        // Side i runs from corner i to corner i + 1; corner i is where sides i − 1 and i meet.
        var lines: [(p: Vec2, d: Vec2)] = []
        for s in sides {
            let m = max(0, s.offsets.max() ?? 0)
            lines.append((Vec2(s.a.x + s.n.x * m, s.a.y + s.n.y * m), s.d))
        }
        var out: [Vec2] = []
        for i in 0..<4 {
            let l0 = lines[(i + 3) % 4], l1 = lines[i]
            let den = l0.d.x * l1.d.y - l0.d.y * l1.d.x
            guard abs(den) > 1e-9 else { return sides.map { $0.a } }
            let t = ((l1.p.x - l0.p.x) * l1.d.y - (l1.p.y - l0.p.y) * l1.d.x) / den
            out.append(Vec2(l0.p.x + l0.d.x * t, l0.p.y + l0.d.y * t))
        }
        return out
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
    let spacing = max(1, o.station * ppm), step = max(0.5, o.sample * ppm)
    let out = o.reachOut * ppm, inn = o.reachIn * ppm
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
                    let k = min(1.2, max(0.4, (c.0 + c.1 + c.2) / max(1, t.0 + t.1 + t.2)))
                    if max(abs(c.0 - t.0 * k), abs(c.1 - t.1 * k), abs(c.2 - t.2 * k)) <= o.tableTolerance { like += 1 }
                }
                plain = Double(like) / Double(unsorted[0].count)
            }
            // A side that does not lie on one plain surface (a page among other papers)
            // is left straight: there is no telling table from page there.
            guard plain >= o.minPlainShare else {
                sides.append(TrimSide(a: a, d: d, n: n, length: len, spacing: spacing,
                                      offsets: [Double](repeating: 0, count: stations), found: 0, plainShare: plain))
                continue
            }
            var seen = 0
            for j in 0..<stations {
                guard let p = profiles[j] else { continue }
                if let e = edgeOffset(p, sideTable: sideTable, refSpan: refSpan, innerSpan: innerSpan, step: step, v: v, options: o) {
                    raw[j] = e.offset
                    if e.seen { seen += 1 }
                }
            }
            // Smooth: a median over neighbouring stations that saw an edge.
            let found = seen
            var offs = [Double](repeating: 0, count: stations)
            if Double(found) >= o.minValidShare * Double(stations) {
                let half = max(1, o.smoothStations / 2)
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
                        let short = j - l <= o.bridgeStations
                        for q in (l + 1)..<j {
                            let f = Double(q - l) / Double(j - l)
                            let e = ml * (1 - f) + m * f
                            offs[q] = short ? e : max(0, e)
                        }
                    } else if last == nil {
                        for q in 0..<j { offs[q] = j <= o.bridgeStations ? m : max(0, m) }
                    }
                    last = j
                }
                if let l = last, let ml = med[l] {
                    for q in (l + 1)..<stations where q < stations {
                        offs[q] = stations - 1 - l <= o.bridgeStations ? ml : max(0, ml)
                    }
                }
                let bridged = offs
                let inset = o.inset * ppm
                for j in 0..<stations where med[j] != nil || bridged[j] != 0 { offs[j] = max(-inn, min(out, offs[j] - inset)) }
            }
            sides.append(TrimSide(a: a, d: d, n: n, length: len, spacing: spacing, offsets: offs, found: found, plainShare: plain))
        }
    }
    return PageTrim(sides: sides)
}

/// Where table gives way to something else along one profile across a side. Samples run
/// from outside the page inwards; `v(k)` is sample k's offset from the outline's side,
/// positive outwards. Nil when the table is not plain at this station or no step is seen.
private func edgeOffset(_ p: [(Double, Double, Double)], sideTable: (Double, Double, Double)?, refSpan: Int,
                        innerSpan: Int, step: Double, v: (Int) -> Double, options o: TrimOptions) -> (offset: Double, seen: Bool)? {
    func dist(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        max(abs(a.0 - b.0), abs(a.1 - b.1), abs(a.2 - b.2))
    }
    // The table: what lies farthest out here, if that is one plain colour, and the
    // side's own table colour.
    var local = (0.0, 0.0, 0.0)
    for k in 0..<refSpan { local.0 += p[k].0; local.1 += p[k].1; local.2 += p[k].2 }
    local = (local.0 / Double(refSpan), local.1 / Double(refSpan), local.2 / Double(refSpan))
    var tables: [(Double, Double, Double)] = []
    if !(0..<refSpan).contains(where: { dist(p[$0], local) > o.tableTolerance }) { tables.append(local) }
    if let t = sideTable { tables.append(t) }
    guard !tables.isEmpty else { return nil }
    // Is the page brighter than the table? Then a darker shade of the table's colour is
    // still table (the page's shadow on it). Judged by the innermost samples.
    var inner = (0.0, 0.0, 0.0)
    for k in (p.count - innerSpan)..<p.count { inner.0 += p[k].0; inner.1 += p[k].1; inner.2 += p[k].2 }
    let innerL = (inner.0 + inner.1 + inner.2) / Double(innerSpan)
    func isTable(_ c: (Double, Double, Double)) -> Bool {
        for t in tables {
            if dist(c, t) <= o.tableTolerance { return true }
            let tl = t.0 + t.1 + t.2
            guard innerL > tl + 3 * o.minContrast, tl > 60 else { continue }
            let cl = c.0 + c.1 + c.2
            guard cl < tl else { continue }
            let k = cl / tl
            guard k > 0.35 else { continue }
            if dist(c, (t.0 * k, t.1 * k, t.2 * k)) <= o.tableTolerance * 0.8 { return true }
        }
        return false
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
    if first == nil { return (v(limit - 1), false) }
    guard var f = first, f > refSpan else { return nil }
    // Something lying beside the page is not the page: if, further in, the table shows
    // again for two millimetres (its own colour, not a shade), look for the edge again
    // from there. Only as far in as a few millimetres past the outline's side, so that
    // print of the table's colour deeper in the page is never taken for table.
    func isPlainTable(_ c: (Double, Double, Double)) -> Bool { tables.contains { dist(c, $0) <= o.tableTolerance } }
    let run = max(4, Int((0.002 / o.sample).rounded()))
    var q0 = f + 1
    while q0 + run < limit, v(q0 + run) > -0.004 * (1 / o.sample) * step {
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
    guard dist(c, near) >= o.minContrast else { return nil }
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

/// Paints every pixel outside the trimmed page white and returns the page's box
/// (x0, y0, width, height), or nil when nothing is left. The box leaves out the odd tab
/// that sticks out: its left side is where the page begins in all but a twentieth of
/// the rows, and so on round.
func paintOutside(_ image: inout RGB8Image, trim: PageTrim) -> (x: Int, y: Int, width: Int, height: Int)? {
    let w = image.width, h = image.height
    var rowMin = [Int](repeating: w, count: h), rowMax = [Int](repeating: -1, count: h)
    var colMin = [Int](repeating: h, count: w), colMax = [Int](repeating: -1, count: w)
    image.pixels.withUnsafeMutableBufferPointer { px in
        for y in 0..<h {
            for x in 0..<w {
                if trim.isOutside(Double(x), Double(y)) {
                    let i = (y * w + x) * 3
                    px[i] = 255; px[i + 1] = 255; px[i + 2] = 255
                } else {
                    if x < rowMin[y] { rowMin[y] = x }
                    if x > rowMax[y] { rowMax[y] = x }
                    if y < colMin[x] { colMin[x] = y }
                    if y > colMax[x] { colMax[x] = y }
                }
            }
        }
    }
    func level(_ values: [Int], _ share: Double) -> Int? {
        guard !values.isEmpty else { return nil }
        let v = values.sorted()
        return v[min(v.count - 1, max(0, Int((Double(v.count - 1) * share).rounded())))]
    }
    let rows = (0..<h).filter { rowMax[$0] >= 0 }, cols = (0..<w).filter { colMax[$0] >= 0 }
    guard let x0 = level(rows.map { rowMin[$0] }, 0.05), let x1 = level(rows.map { rowMax[$0] }, 0.95),
          let y0 = level(cols.map { colMin[$0] }, 0.05), let y1 = level(cols.map { colMax[$0] }, 0.95),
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
    /// the place `toSource` sends it to (between the four nearest pixels). White where
    /// that falls outside this picture.
    func warped(width nw: Int, height nh: Int, toSource h: [Double]) -> RGB8Image {
        var out = RGB8Image(width: nw, height: nh)
        let w = width, hh = height
        pixels.withUnsafeBufferPointer { src in
            out.pixels.withUnsafeMutableBufferPointer { dst in
                for y in 0..<nh {
                    for x in 0..<nw {
                        let p = applyHomography(h, Double(x), Double(y))
                        let o = (y * nw + x) * 3
                        guard p.x > -1, p.y > -1, p.x < Double(w), p.y < Double(hh) else {
                            dst[o] = 255; dst[o + 1] = 255; dst[o + 2] = 255
                            continue
                        }
                        let fx = p.x.rounded(.down), fy = p.y.rounded(.down)
                        let ax = p.x - fx, ay = p.y - fy
                        let x0 = Int(fx), y0 = Int(fy)
                        for c in 0..<3 {
                            func at(_ xi: Int, _ yi: Int) -> Double {
                                guard xi >= 0, yi >= 0, xi < w, yi < hh else { return 255 }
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
            let n = s.offsets.count
            var slope = 0.0, level = s.offsets.first ?? 0
            if n >= 12 {
                // Leave out the ends, where the next side's edge is read.
                let lo = n / 20, hi = n - 1 - n / 20
                let gap = (hi - lo) / 2
                var slopes: [Double] = []
                for j in lo...(hi - gap) { slopes.append((s.offsets[j + gap] - s.offsets[j]) / (Double(gap) * s.spacing)) }
                slopes.sort()
                slope = slopes[slopes.count / 2]
                var rest = (lo...hi).map { s.offsets[$0] - slope * Double($0) * s.spacing }
                rest.sort()
                level = rest[min(rest.count - 1, Int(Double(rest.count - 1) * 0.9))]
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

/// What `finishPagePicture` did.
struct PageFinish {
    var shading: ShadingReport?
    /// Stations that saw the paper's edge, and stations in all, over the four sides.
    var edgeStations = 0
    var stations = 0
    /// The picture's stretch to the paper's size, along x and along y. Nil when not scaled.
    var scale: (x: Double, y: Double)?
    /// Set when the page was made a true rectangle: how far its worst corner was from a
    /// right angle (degrees) and its worst pair of opposite sides from equal (percent).
    var squared: (angle: Double, sides: Double)?
    var notes: [String] = []
}

/// Steps 2 to 4 of this file's header on the working picture: finds the paper's edge,
/// evens the light, paints the outside white, crops, and makes the picture the paper's
/// size. `image` and `layout` come back as the finished picture and its layout.
/// `corners` are the outline's corners on the flat sheet (s, t); `creaseS` the creases.
func finishPagePicture(_ image: inout RGB8Image, layout: inout FlattenLayout, corners: [Vec2], creaseS: [Double],
                       follow: Bool, trimOptions: TrimOptions, whiteOutside: Bool,
                       shading: ShadingOptions?, paper: (short: Double, long: Double)?, square: Bool = true) -> PageFinish {
    var done = PageFinish()
    let work = layout
    func px(_ s: Double, _ t: Double) -> Vec2 { let p = work.pixel(s: s, t: t); return Vec2(p.x, p.y) }
    let quad = corners.map { px($0.x, $0.y) }
    var trim = follow ? findPageTrim(image, page: quad, pixelsPerMeter: work.pixelsPerMeter, options: trimOptions) : nil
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
    if let so = shading {
        let folds = creaseS.map { (px($0, 0), px($0, 0.1)) }
        done.shading = evenShading(&image, page: quad, creases: folds, pixelsPerMeter: work.pixelsPerMeter,
                                   options: so, applyBeyond: trimOptions.reachOut * work.pixelsPerMeter)
    }
    guard let t = trim else { return done }
    var box: (x: Int, y: Int, width: Int, height: Int)?
    if whiteOutside {
        box = paintOutside(&image, trim: t)
    } else {
        // Not painted: still crop to the outline's own box.
        let xs = t.outerQuad().map { $0.x }, ys = t.outerQuad().map { $0.y }
        let x0 = max(0, Int((xs.min() ?? 0).rounded(.up))), x1 = min(image.width - 1, Int((xs.max() ?? 0).rounded(.down)))
        let y0 = max(0, Int((ys.min() ?? 0).rounded(.up))), y1 = min(image.height - 1, Int((ys.max() ?? 0).rounded(.down)))
        if x1 > x0, y1 > y0 { box = (x0, y0, x1 - x0 + 1, y1 - y0 + 1) }
    }
    // A true rectangle: the four corners of the trimmed page go to the corners of the
    // picture, in one resample that also makes it the paper's size.
    if square, let q = t.fittedQuad() {
        func len(_ i: Int) -> Double { let a = q[i], b = q[(i + 1) % 4]; return ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot() }
        let l = (0..<4).map(len)
        var angle = 0.0
        for i in 0..<4 {
            let a = q[(i + 3) % 4], b = q[i], c = q[(i + 1) % 4]
            let ux = a.x - b.x, uy = a.y - b.y, vx = c.x - b.x, vy = c.y - b.y
            let cosine = (ux * vx + uy * vy) / max(1e-9, (ux * ux + uy * uy).squareRoot() * (vx * vx + vy * vy).squareRoot())
            angle = max(angle, abs(acos(max(-1, min(1, cosine))) * 180 / .pi - 90))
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
            if pw > 0, ph > 0, abs(pw / mw - 1) <= 0.10, abs(ph / mh - 1) <= 0.10 {
                tw = Int(pw); th = Int(ph)
                scale = (pw / mw, ph / mh)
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
            if let to = best, let h = homography(from: q, to: to), let back = invert3(h) {
                image = image.warped(width: tw, height: th, toSource: back)
                layout = work
                layout.warp = h; layout.unwarp = back
                layout.width = tw; layout.height = th
                done.scale = scale
                done.squared = (angle, uneven)
                return done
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
        if tw > 0, th > 0, abs(fx - 1) <= 0.10, abs(fy - 1) <= 0.10 {
            image = image.resampled(width: tw, height: th)
            layout.xScale = fx; layout.yScale = fy
            layout.width = tw; layout.height = th
            done.scale = (fx, fy)
        }
    }
    return done
}
