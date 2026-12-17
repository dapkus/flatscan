import Foundation

// Limits named by cleanup row 16 (docs/STAGES.md). Each value is the literal that stood in the code, in the
// type the code gave it, and the code was not changed otherwise. The comment after a constant gives its unit or
// share where that is known; where there is none, unit, bin and source were not recorded. Grouped by the
// function that uses them; the header names the first.
// init
private let aLimit1: Double = 1e-9
// evenSeams
private let xLoLimit2: Int = 40
private let yLoLimit3: Int = 40
// findSeams
private let ppmFactor4: Double = 0.0015
private let nbLimit5: Int = 40
private let swLimit6: Int = 8
private let findSeamsLimit7: Int = 3
private let binFactor8: Double = 4
private let nLimit9: Int = 12
private let findSeamsLimit10: Int = 3
private let lFactor11: Double = 4
private let findSeamsLimit12: Int = 3
private let findSeamsFactor13: Double = 3
private let findSeamsFactor14: Double = 3
private let doubleOffset15: Double = 0.0025
private let countLimit21: Int = 3
// evenSeam
private let ppmFactor17: Double = 0.004
private let ppmFactor18: Double = 0.002
private let ppmOffset19: Double = 0.006
private let nsLimit20: Int = 6
private let ndLimit21: Int = 8
// paper
private let nLimit22: Int = 12
private let nFactor23: Double = 0.85
private let paperLimit24: Int = 3
private let binsValue25: Int = 256
// evenSeam
private let ppmFactor26: Double = 0.0005
private let ppmFactor27: Double = 0.008
private let countValue28: Int = 3
private let evenSeamLimit29: Int = 3
private let countValue30: Int = 3
private let evenSeamLimit31: Int = 3
private let evenSeamLimit32: Int = 3
private let evenSeamLimit33: Int = 3
private let evenSeamLimit34: Int = 3
private let evenSeamLimit35: Int = 3
private let cLimit36: Double = 3
private let evenSeamLimit37: Int = 3
private let evenSeamLimit38: Int = 3
private let v1Factor39: Double = 0.25
private let sOffset40: Double = 0.25
private let evenSeamOffset41: Double = 0.25
private let evenSeamLimit42: Int = 3
private let evenSeamLimit43: Int = 3
private let evenSeamValue44: Double = 3
private let vLimit45: Double = 255

// The light at a fold, as the photo shows it.
//
// A sheet folded and laid open again stands up in a ridge or sinks in a valley at the
// fold. One flank faces the lamp, the other the table: the paper's brightness and its
// tint step at the fold line, and on each flank they fade back to the panel's own light
// over a few centimetres. The step is as sharp as the fold; the fade is smooth.
//
// `evenShading` fits smooth light to each panel of the fold model, and the model has
// folds along one direction only. A fold the other way (a letter folded lengthwise and
// then across) has no panel boundary there, and no smooth map can follow a step. So,
// before the smooth light is fitted:
//
//   1. Look for a line right across the page, along either of the picture's directions,
//      where bare paper's level steps: a sharp change between the paper just before the
//      line and just after it, over and above the drift on each side. The step may go
//      either way and change sign along the line (a ridge lit from one end), and may
//      change the tint as much as it likes. It must show in most strips across the page:
//      the edge of a block of print does not run the whole way.
//   2. Follow the line station by station to where the step is sharpest.
//   3. On each side apart, measure bare paper in small cells from the line outwards, each
//      channel on its own (a high percentile, then closed over a few cells, so that lines
//      of print are stepped over: ink is never taken for paper).
//   4. Scale each side so that its paper keeps one level from the line out to where the
//      fade ends, and so that both sides meet at one level on the line. The two sides are
//      scaled apart right up to the line, and mixed only within a millimetre of it.
//
// A station where the paper's level changes sharply on the way out is left alone: that
// is print (a tinted band, a picture), not light. Pixels are only scaled, every one by
// the paper's level at its place, so print keeps its contrast against the paper.

/// A line across the picture where the paper's light steps.
struct LightSeam: Equatable {
    /// The line runs along x (its place is a y), or along y (its place is an x).
    var alongX: Bool
    /// Its place where it crosses the page's middle, and its slope along the page.
    var at: Double
    var slope: Double
    /// Strips of the page the step showed in, of twelve.
    var strips: Int
    /// Middle size of the step (log of the ratio).
    var step: Double
}

private let seamStrips = 12

/// The part of each row of the picture that lies inside the page, `keepOff` pixels in.
private struct PageRows {
    var lo: [Int], hi: [Int]
    var xLo = 0, xHi = -1, yLo = 0, yHi = -1
    init(width w: Int, height h: Int, sides: [(a: Double, b: Double, c: Double)], keepOff: Double) {
        lo = [Int](repeating: w, count: h); hi = [Int](repeating: -1, count: h)
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        for y in 0..<h {
            var l = 0.0, r = Double(w - 1)
            var ok = true
            for s in sides {
                let k = s.b * Double(y) + s.c - keepOff
                if abs(s.a) < aLimit1 {
                    if k < 0 { ok = false; break }
                } else if s.a > 0 { l = max(l, -k / s.a) } else { r = min(r, -k / s.a) }
            }
            guard ok, l <= r else { continue }
            lo[y] = Int(l.rounded(.up)); hi[y] = Int(r.rounded(.down))
            guard lo[y] <= hi[y] else { continue }
            x0 = min(x0, lo[y]); x1 = max(x1, hi[y]); y0 = min(y0, y); y1 = max(y1, y)
        }
        xLo = x0; xHi = x1; yLo = y0; yHi = y1
    }
}

/// Finds the fold lines the light shows and evens the light across each, in place.
/// `sides` are the page's sides as a·x + b·y + c, positive inside. Returns the seams
/// that were evened. `ways`: lines along x (true), along y (false), or both. `least`: a
/// seam whose middle step is smaller than this is not taken (see
/// `ShadingOptions.seamStepUnfolded`).
@discardableResult
func evenSeams(_ image: inout RGB8Image, sides: [(a: Double, b: Double, c: Double)],
               pixelsPerMeter ppm: Double, along ways: [Bool] = [true, false], least: Double = 0,
               options: ShadingOptions) -> [LightSeam] {
    let w = image.width, h = image.height
    let rows = PageRows(width: w, height: h, sides: sides, keepOff: max(2, options.keepOff * ppm))
    guard rows.xHi - rows.xLo > xLoLimit2, rows.yHi - rows.yLo > yLoLimit3 else { return [] }
    var done: [LightSeam] = []
    for alongX in ways {
        for seam in findSeams(image, rows: rows, alongX: alongX, ppm: ppm, options: options)
        where seam.step >= least && evenSeam(&image, seam, rows: rows, ppm: ppm, options: options) {
            done.append(seam)
        }
    }
    return done
}

/// Step 1: the lines along one of the picture's directions, strongest first.
private func findSeams(_ image: RGB8Image, rows: PageRows, alongX: Bool, ppm: Double,
                       options: ShadingOptions) -> [LightSeam] {
    let w = image.width
    let aLo = alongX ? rows.xLo : rows.yLo, aHi = alongX ? rows.xHi : rows.yHi
    let cLo = alongX ? rows.yLo : rows.xLo, cHi = alongX ? rows.yHi : rows.xHi
    let strips = seamStrips
    let bin = max(3, Int((ppmFactor4 * ppm).rounded()))
    let nb = (cHi - cLo + 1) / bin, sw = (aHi - aLo + 1) / strips
    guard nb > nbLimit5, sw >= swLimit6 else { return [] }
    let levels = 64
    var hist = [UInt32](repeating: 0, count: strips * nb * 3 * levels)
    var count = [Int32](repeating: 0, count: strips * nb)
    image.pixels.withUnsafeBufferPointer { px in
        var y = rows.yLo
        while y <= rows.yHi {
            var x = max(rows.lo[y], rows.xLo)
            if x % 2 != 0 { x += 1 }
            let end = rows.hi[y]
            while x <= end {
                let al = (alongX ? x : y) - aLo, ac = (alongX ? y : x) - cLo
                let k = al / sw, b = ac / bin
                if k < strips, b < nb {
                    let i = (y * w + x) * 3
                    let base = (k * nb + b) * 3 * levels
                    for ch in 0..<findSeamsLimit7 { hist[base + ch * levels + Int(px[i + ch]) >> 2] += 1 }
                    count[k * nb + b] += 1
                }
                x += 2
            }
            y += 2
        }
    }
    // Log of bare paper's level in every strip and bin; nan where there is too little.
    let fullCount = Double(sw * bin) / binFactor8
    var paper = [Double](repeating: .nan, count: strips * nb * 3)
    for i in 0..<strips * nb {
        let n = Int(count[i])
        guard Double(n) >= 0.5 * fullCount, n >= nLimit9 else { continue }
        let want = Int(Double(n) * options.percentile)
        for ch in 0..<findSeamsLimit10 {
            let l = paperBin(hist, base: i * 3 * levels + ch * levels, bins: levels, want: want)
            paper[i * 3 + ch] = log(Double(l) * lFactor11 + 2)
        }
    }
    // step[k][b]: the change across bin b, less the drift on either side of it.
    var step = [Double](repeating: 0, count: strips * nb)
    for k in 0..<strips {
        for b in 6..<(nb - 6) {
            var best = 0.0
            for ch in 0..<findSeamsLimit12 {
                func p(_ o: Int) -> Double { paper[(k * nb + b + o) * 3 + ch] }
                let nearLo = 0.5 * (p(-3) + p(-2)), farLo = (p(-6) + p(-5) + p(-4)) / findSeamsFactor13
                let nearHi = 0.5 * (p(1) + p(2)), farHi = (p(3) + p(4) + p(5)) / findSeamsFactor14
                let s = abs(nearHi - nearLo) - max(abs(nearLo - farLo), abs(farHi - nearHi))
                if s.isNaN { best = 0; break }
                best = max(best, s)
            }
            step[k * nb + b] = best
        }
    }
    // Lines: every place and slope; the strips that show a step there.
    struct Line { var n: Int; var size: Double; var bin: Int; var slope: Double }
    var lines: [Line] = []
    let minPanel = options.minPanel * ppm
    let need = Int((options.seamShare * Double(strips)).rounded(.up))
    var v = [Double](repeating: 0, count: strips)
    for si in 0...40 {
        let slope = -0.05 + doubleOffset15 * Double(si)
        var off = [Int](repeating: 0, count: strips)
        for k in 0..<strips {
            let u: Double = (Double(k) + 0.5 - Double(strips) / 2) * Double(sw)
            off[k] = Int((slope * u / Double(bin)).rounded())
        }
        for b in 12..<(nb - 12) {
            guard Double(b * bin) >= minPanel, Double((nb - b) * bin) >= minPanel else { continue }
            var n = 0
            for k in 0..<strips {
                let j = min(nb - 3, max(2, b + off[k]))
                let s = max(step[k * nb + j - 1], step[k * nb + j], step[k * nb + j + 1])
                v[k] = s
                if s >= options.seamStep { n += 1 }
            }
            if n >= need { lines.append(Line(n: n, size: v.sorted()[strips / 2], bin: b, slope: slope)) }
        }
    }
    lines.sort { $0.n != $1.n ? $0.n > $1.n : $0.size > $1.size }
    var out: [Line] = []
    for l in lines where out.count < countLimit21 {
        if out.allSatisfy({ Double(abs($0.bin - l.bin) * bin) >= minPanel }) { out.append(l) }
    }
    return out.map {
        LightSeam(alongX: alongX, at: Double(cLo) + (Double($0.bin) + 0.5) * Double(bin), slope: $0.slope,
                  strips: $0.n, step: $0.size)
    }
}

/// Steps 2 to 4 for one seam. False, and the picture untouched, when the paper beside
/// the line cannot be followed over at least half its length.
private func evenSeam(_ image: inout RGB8Image, _ seam: LightSeam, rows: PageRows, ppm: Double,
                      options: ShadingOptions) -> Bool {
    let w = image.width, h = image.height
    let alongX = seam.alongX
    let aLo = alongX ? rows.xLo : rows.yLo, aHi = alongX ? rows.xHi : rows.yHi
    let cLo = alongX ? rows.yLo : rows.xLo, cHi = alongX ? rows.yHi : rows.xHi
    let aMid = Double(aLo + aHi) / 2
    let sp = max(8, Int((ppmFactor17 * ppm).rounded()))
    let ns = (aHi - aLo + 1) / sp
    let cp = max(4, Int((ppmFactor18 * ppm).rounded()))
    // The paper bends over a millimetre or two at the fold: measured from beyond that.
    let keep = max(1, Int((options.keepOff * ppm).rounded()))
    let lean = abs(seam.slope) * Double(aHi - aLo) / 2 + ppmOffset19 * ppm
    let room = min(seam.at - Double(cLo), Double(cHi) - seam.at) - lean
    let nd = Int(min(options.seamReach * ppm, room)) / cp
    guard ns >= nsLimit20, nd >= ndLimit21 else { return false }

    /// Bare paper in a box of the page, every channel; nil when too little of it is page.
    /// `hist` is room for the count, 3 × 256, each band of stations its own.
    func paper(_ hist: inout [Int], _ image: RGB8Image, along a0: Int, _ a1: Int, across c0: Int, _ c1: Int) -> (Double, Double, Double)? {
        for i in 0..<hist.count { hist[i] = 0 }
        var n = 0
        let total = max(1, (a1 - a0) * (c1 - c0))
        image.pixels.withUnsafeBufferPointer { px in
            for ac in c0..<c1 {
                for al in a0..<a1 {
                    let x = alongX ? al : ac, y = alongX ? ac : al
                    guard y >= 0, y < h, x >= rows.lo[y], x <= rows.hi[y] else { continue }
                    let i = (y * w + x) * 3
                    hist[Int(px[i])] += 1; hist[256 + Int(px[i + 1])] += 1; hist[512 + Int(px[i + 2])] += 1
                    n += 1
                }
            }
        }
        guard n >= nLimit22, n * 10 >= total * 7 else { return nil }
        let want = Int(Double(n) * nFactor23)
        var v = [0.0, 0.0, 0.0]
        for ch in 0..<paperLimit24 { v[ch] = Double(max(1, paperBin(hist, base: ch * 256, bins: binsValue25, want: want))) }
        return (v[0], v[1], v[2])
    }

    // 2. Where the step is sharpest at each station.
    let fine = max(2, Int((ppmFactor26 * ppm).rounded()))
    let look = Int((ppmFactor27 * ppm).rounded()) / fine
    var pos = [Double](repeating: 0, count: ns)
    // Each station alone, read from the picture as it is: the stations run in bands at
    // once (Flatten.swift), here and in step 3.
    pos.withUnsafeMutableBufferPointer { pos in
        concurrentBands(ns, minBand: 1) { stations in
            var hist = [Int](repeating: 0, count: countValue28 * 256)
            for s in stations {
                let a0 = aLo + s * sp
                let c0 = seam.at + seam.slope * (Double(a0) + Double(sp) / 2 - aMid)
                pos[s] = c0
                var prof: [(Double, Double, Double)?] = []
                let start = Int(c0) - look * fine
                for j in 0..<(2 * look) {
                    prof.append(paper(&hist, image, along: a0, a0 + sp, across: start + j * fine, start + (j + 1) * fine))
                }
                var best = 0.0
                let k = 4
                guard prof.count > 2 * k else { continue }
                for j in k...(prof.count - k) {
                    var lo = [0.0, 0.0, 0.0], hi = [0.0, 0.0, 0.0]
                    var whole = true
                    for o in 0..<k {
                        guard let a = prof[j - 1 - o], let b = prof[j + o] else { whole = false; break }
                        lo[0] += log(a.0); lo[1] += log(a.1); lo[2] += log(a.2)
                        hi[0] += log(b.0); hi[1] += log(b.1); hi[2] += log(b.2)
                    }
                    guard whole else { continue }
                    let d = (0..<evenSeamLimit29).map { abs(hi[$0] - lo[$0]) / Double(k) }.max()!
                    if d > best { best = d; pos[s] = Double(start + j * fine) }
                }
            }
        }
    }
    let raw = pos
    for s in 0..<ns {
        let near = raw[max(0, s - 2)...min(ns - 1, s + 2)].sorted()
        pos[s] = near[near.count / 2]
    }

    // 3. Bare paper on each side, cell by cell outwards. lev[side][s][d][ch], log.
    var lev = [Double](repeating: .nan, count: 2 * ns * nd * 3)
    @inline(__always) func li(_ side: Int, _ s: Int, _ d: Int) -> Int { ((side * ns + s) * nd + d) * 3 }
    let stationPos = pos
    lev.withUnsafeMutableBufferPointer { lev in
        concurrentBands(ns, minBand: 1) { stations in
            var hist = [Int](repeating: 0, count: countValue30 * 256)
            for s in stations {
                let a0 = aLo + s * sp
                let p = Int(stationPos[s].rounded())
                for d in 0..<nd {
                    if let v = paper(&hist, image, along: a0, a0 + sp, across: p - keep - (d + 1) * cp, p - keep - d * cp) {
                        let i = li(0, s, d); lev[i] = log(v.0); lev[i + 1] = log(v.1); lev[i + 2] = log(v.2)
                    }
                    if let v = paper(&hist, image, along: a0, a0 + sp, across: p + keep + d * cp, p + keep + (d + 1) * cp) {
                        let i = li(1, s, d); lev[i] = log(v.0); lev[i + 1] = log(v.1); lev[i + 2] = log(v.2)
                    }
                }
            }
        }
    }
    // A side with a cell missing cannot be followed.
    var ok = [Bool](repeating: true, count: 2 * ns)
    for side in 0..<2 {
        for s in 0..<ns {
            for d in 0..<nd where lev[li(side, s, d)].isNaN { ok[side * ns + s] = false }
            if !ok[side * ns + s] { for d in 0..<nd { for ch in 0..<evenSeamLimit31 { lev[li(side, s, d) + ch] = 0 } } }
        }
    }
    // A fold is not quite straight: the cell next to the line may hold a little of the
    // other side. Where it breaks from the run of the two cells beyond it, they stand
    // for it.
    for side in 0..<2 {
        for s in 0..<ns where ok[side * ns + s] {
            var other = false
            for ch in 0..<evenSeamLimit32 {
                let run = 2 * lev[li(side, s, 1) + ch] - lev[li(side, s, 2) + ch]
                if abs(lev[li(side, s, 0) + ch] - run) > options.seamSmooth { other = true }
            }
            if other {
                for ch in 0..<evenSeamLimit33 { lev[li(side, s, 0) + ch] = 2 * lev[li(side, s, 1) + ch] - lev[li(side, s, 2) + ch] }
            }
        }
    }
    // Step over lines of print: close over five cells outwards, then along the line.
    // Past each end the run is carried on as it was going (reflected through its end
    // value), so that a level rising from the fold is not flattened at the fold.
    func close(count: Int, _ get: (Int) -> Double, _ set: (Int, Double) -> Void) {
        let k = 2
        guard count > 2 * k else { return }
        let a = (0..<count).map(get)
        func ext(_ i: Int) -> Double {
            if i < 0 { return 2 * a[0] - a[min(count - 1, -i)] }
            if i >= count { return 2 * a[count - 1] - a[max(0, 2 * (count - 1) - i)] }
            return a[i]
        }
        // b[i + k] is the greatest of a over i − k … i + k, for i from −k to count + k − 1.
        var b = [Double](repeating: 0, count: count + 2 * k)
        for i in -k..<(count + k) {
            var m = -Double.infinity
            for o in -k...k { m = max(m, ext(i + o)) }
            b[i + k] = m
        }
        for i in 0..<count {
            var m = Double.infinity
            for o in -k...k { m = min(m, b[i + o + k]) }
            set(i, m)
        }
    }
    for side in 0..<2 {
        for ch in 0..<evenSeamLimit34 {
            for s in 0..<ns where ok[side * ns + s] {
                close(count: nd, { lev[li(side, s, $0) + ch] }, { lev[li(side, s, $0) + ch] = $1 })
            }
            // Along the line, over each run of stations that can be followed.
            var s = 0
            while s < ns {
                guard ok[side * ns + s] else { s += 1; continue }
                var e = s
                while e + 1 < ns, ok[side * ns + e + 1] { e += 1 }
                for d in 0..<nd {
                    close(count: e - s + 1, { lev[li(side, s + $0, d) + ch] }, { lev[li(side, s + $0, d) + ch] = $1 })
                }
                s = e + 1
            }
        }
    }
    // A sharp change on the way out is print, not light.
    for side in 0..<2 {
        for s in 0..<ns where ok[side * ns + s] {
            for ch in 0..<evenSeamLimit35 {
                // Light fades over several cells; the edge of print falls between two.
                func change(_ d: Int) -> Double {
                    d >= 1 && d < nd ? abs(lev[li(side, s, d) + ch] - lev[li(side, s, d - 1) + ch]) : 0
                }
                for d in 1..<nd {
                    let c = change(d)
                    if c > options.seamSmooth + max(change(d - 1), change(d + 1)) || c > cLimit36 * options.seamSmooth {
                        ok[side * ns + s] = false
                    }
                }
            }
        }
    }
    var valid = (0..<ns).map { ok[$0] && ok[ns + $0] ? 1.0 : 0.0 }
    guard valid.reduce(0, +) >= 0.5 * Double(ns) else { return false }
    let v0 = valid

    // 4. The gain: each side level out to where the fade ends, both meeting on the line.
    var gain = [Double](repeating: 0, count: 2 * ns * nd * 3)   // log
    let tail = 4
    for s in 0..<ns where v0[s] > 0 {
        for ch in 0..<evenSeamLimit37 {
            var ref = [0.0, 0.0]
            for side in 0..<2 {
                let far = (nd - tail..<nd).map { lev[li(side, s, $0) + ch] }.sorted()
                ref[side] = 0.5 * (far[1] + far[2])
            }
            let target = 0.5 * (ref[0] + ref[1])
            for side in 0..<2 {
                for d in 0..<nd {
                    let t = 0.5 * (1 + cos(Double.pi * (Double(d) + 0.5) / Double(nd)))
                    let fade = d >= nd - tail ? Double(nd - 1 - d) / Double(tail) : 1
                    let g = (ref[side] - lev[li(side, s, d) + ch]) * fade + (target - ref[side]) * t
                    gain[li(side, s, d) + ch] = min(log(options.maxGain), max(log(options.minGain), g))
                }
            }
        }
    }
    // The light runs on along the fold: a short stretch that could not be followed (a
    // crumple, a word of print on the line, the page's ragged end) takes the gain of the
    // stations on either side of it. A long one is left alone.
    let bridge = 5
    var s = 0
    while s < ns {
        guard v0[s] == 0 else { s += 1; continue }
        var e = s
        while e + 1 < ns, v0[e + 1] == 0 { e += 1 }
        let before = s - 1, after = e + 1
        if e - s + 1 <= bridge, before >= 0 || after < ns {
            for k in s...e {
                let u = before < 0 ? 1.0 : (after >= ns ? 0.0 : Double(k - before) / Double(after - before))
                let a = max(0, before), b = min(ns - 1, after)
                for side in 0..<2 {
                    for d in 0..<nd {
                        for ch in 0..<evenSeamLimit38 {
                            gain[li(side, k, d) + ch] = gain[li(side, a, d) + ch] * (1 - u) + gain[li(side, b, d) + ch] * u
                        }
                    }
                }
                valid[k] = 1
            }
        }
        s = e + 1
    }
    let v1 = valid
    for s in 0..<ns {
        valid[s] = v1[s] > 0 ? min(1, v1Factor39 * v1[max(0, s - 1)] + 0.5 * v1[s] + sOffset40 * v1[min(ns - 1, s + 1)] + evenSeamOffset41) : 0
        for side in 0..<2 {
            for d in 0..<nd { for ch in 0..<evenSeamLimit42 { gain[li(side, s, d) + ch] *= valid[s] } }
        }
    }
    for i in gain.indices { gain[i] = exp(gain[i]) }

    let blend = max(1.0, options.seamBlend * ppm)
    let reach = Double(keep + nd * cp)
    gain.withUnsafeBufferPointer { g in
        image.pixels.withUnsafeMutableBufferPointer { px in
            // Each pixel alone, in place: the stretches along the line run in bands at once.
            concurrentBands(aHi - aLo + 1) { band in
                let along = (aLo + band.lowerBound)..<(aLo + band.upperBound)
                for al in along {
                    let sf = min(max((Double(al - aLo) + 0.5) / Double(sp) - 0.5, 0), Double(ns - 1))
                    let s0 = min(ns - 2, Int(sf)), s1 = s0 + 1
                    let ax = sf - Double(s0)
                    let line = pos[s0] * (1 - ax) + pos[s1] * ax
                    let from = max(cLo, Int((line - reach).rounded(.up))), to = min(cHi, Int((line + reach).rounded(.down)))
                    guard from <= to else { continue }
                    for ac in from...to {
                        let x = alongX ? al : ac, y = alongX ? ac : al
                        guard x >= rows.lo[y], x <= rows.hi[y] else { continue }
                        let dd = Double(ac) - line
                        // Nearer the line than was measured, the fade is carried on as it runs
                        // over the first two cells.
                        let df = min(max((abs(dd) - Double(keep)) / Double(cp) - 0.5, -1.5), Double(nd - 1))
                        let d0 = max(0, min(nd - 2, Int(df.rounded(.down)))), ad = df - Double(d0)
                        @inline(__always) func at(_ side: Int, _ ch: Int) -> Double {
                            let i00 = ((side * ns + s0) * nd + d0) * 3 + ch, i10 = ((side * ns + s1) * nd + d0) * 3 + ch
                            let v = (g[i00] * (1 - ax) + g[i10] * ax) * (1 - ad) + (g[i00 + 3] * (1 - ax) + g[i10 + 3] * ax) * ad
                            return min(options.maxGain, max(options.minGain, v))
                        }
                        let i = (y * w + x) * 3
                        for ch in 0..<evenSeamLimit43 {
                            var k: Double
                            if abs(dd) < blend {
                                let u = (dd + blend) / (2 * blend), m = u * u * (evenSeamValue44 - 2 * u)
                                k = at(0, ch) * (1 - m) + at(1, ch) * m
                            } else {
                                k = at(dd < 0 ? 0 : 1, ch)
                            }
                            if abs(dd) > reach { k = 1 }
                            let v = Double(px[i + ch]) * k
                            px[i + ch] = v >= vLimit45 ? 255 : UInt8(v + 0.5)
                        }
                    }
                }
            }
        }
    }
    return true
}
