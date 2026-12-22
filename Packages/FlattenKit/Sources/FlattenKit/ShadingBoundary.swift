import Foundation

// Where one panel's light ends and the next one's begins.
//
// `evenShading` divides each panel of the page by its own light, and the panels meet at
// straight lines: the fold model's creases, moved to a jump in the paper's light where one
// is found (`creasesFromLight`). The light does not always step on that line. The fold
// model can put a crease some millimetres off, or at a slant; the shadow in a book's
// gutter ends on a curve. Paper between the line and the real step is then divided by the
// wrong panel's light and comes out as a band the photo does not have.
//
// Once each panel's light is modelled, the paper itself says where the step is. Along
// every crease, station by station, the paper's level is read in thin slices across it,
// out to `creaseReach` on each side. A slice whose paper fits one panel's light, and
// clearly not the other's, is a witness for that panel. The boundary at that station is
// put where the witnesses change sides. Stations with no witness (the two lights are the
// same there, or print covers the paper) take their place from their neighbours. The
// creases stay where they are for everything else; only the light's boundary bends.

/// How far the light's boundary lies from each crease's straight line, along its length.
struct CreaseShifts {
    /// Stations along a crease, and their spacing, pixels.
    var stations = 0
    var spacing = 1.0
    /// Per crease: where its first station begins, along the crease, pixels.
    var low: [Double] = []
    /// `[crease * stations + station]`: the boundary's distance from the line there,
    /// pixels along the crease's normal.
    var shift: [Double] = []
    /// Per crease: whether any station is shifted, and the largest shift, pixels.
    var bent: [Bool] = []
    var most: [Double] = []

    /// The shift of crease `j` (the line a·x + b·y + c = 0) abreast of a point.
    @inline(__always)
    func at(_ j: Int, _ a: Double, _ b: Double, _ fx: Double, _ fy: Double) -> Double {
        let u = (a * fy - b * fx - low[j]) / spacing - 0.5
        let k = min(max(u, 0), Double(stations - 1))
        let k0 = min(stations - 1, Int(k)), k1 = min(stations - 1, k0 + 1)
        let t = k - Double(k0)
        return shift[j * stations + k0] * (1 - t) + shift[j * stations + k1] * t
    }
}

/// Finds, for every crease, where the paper's light passes from the panel before it to the
/// panel after it (see the head of this file). `folds` are the creases in panel order,
/// `field` the panels' light as `evenShading` holds it (`[panel][cell * 3 + channel]` on a
/// grid of `gw` by `gh` cells of `cell` pixels). Panel `j` lies where crease `j`'s line is
/// negative, panel `j + 1` where it is positive.
func creaseShiftsFromLight(_ image: RGB8Image, page: [Vec2], sides: [(a: Double, b: Double, c: Double)],
                           folds: [(a: Double, b: Double, c: Double)], field: [[Double]], gw: Int, gh: Int,
                           cell: Double, pixelsPerMeter: Double) -> CreaseShifts {
    var out = CreaseShifts()
    let w = image.width, h = image.height
    guard !folds.isEmpty, field.count == folds.count + 1 else { return out }
    let reach = ShadingLimits.creaseReach * pixelsPerMeter
    let slice = max(2.0, ShadingLimits.boundarySlice * pixelsPerMeter)
    let half = max(2, Int(reach / slice))
    let nb = 2 * half
    let keepOff = ShadingLimits.keepOff * pixelsPerMeter
    // Stations: one a cell, along the longest way any crease crosses the page.
    var lows: [Double] = [], longest = 0.0
    for f in folds {
        let us = page.map { f.a * $0.y - f.b * $0.x }
        lows.append(us.min() ?? 0)
        longest = max(longest, (us.max() ?? 0) - (us.min() ?? 0))
    }
    let stations = max(1, Int((longest / cell).rounded(.up)))
    out.stations = stations
    out.spacing = cell
    out.low = lows
    out.shift = [Double](repeating: 0, count: folds.count * stations)
    out.bent = [Bool](repeating: false, count: folds.count)
    out.most = [Double](repeating: 0, count: folds.count)
    let cx = (page[0].x + page[1].x + page[2].x + page[3].x) / 4
    let cy = (page[0].y + page[1].y + page[2].y + page[3].y) / 4

    /// A panel's light at a point, as the division reads it.
    func light(_ p: Int, _ x: Double, _ y: Double, _ ch: Int) -> Double {
        let gxf = min(max(x / cell - 0.5, 0), Double(gw - 1)), gyf = min(max(y / cell - 0.5, 0), Double(gh - 1))
        let gx0 = min(gw - 1, Int(gxf)), gx1 = min(gw - 1, gx0 + 1)
        let gy0 = min(gh - 1, Int(gyf)), gy1 = min(gh - 1, gy0 + 1)
        let ax = gxf - Double(gx0), ay = gyf - Double(gy0)
        let f = field[p]
        let top = f[(gy0 * gw + gx0) * 3 + ch] * (1 - ax) + f[(gy0 * gw + gx1) * 3 + ch] * ax
        let bot = f[(gy1 * gw + gx0) * 3 + ch] * (1 - ax) + f[(gy1 * gw + gx1) * 3 + ch] * ax
        return top * (1 - ay) + bot * ay
    }

    let levels = 64
    let step = w * h > 600_000 ? 2 : 1
    for (j, f) in folds.enumerated() {
        // The paper's level in every slice of every station.
        var hist = [UInt16](repeating: 0, count: stations * nb * 3 * levels)
        var count = [Int32](repeating: 0, count: stations * nb)
        image.pixels.withUnsafeBufferPointer { px in
            var y = 0
            while y < h {
                let fy = Double(y)
                var x = 0
                while x < w {
                    defer { x += step }
                    let fx = Double(x)
                    let d = f.a * fx + f.b * fy + f.c
                    guard abs(d) < reach else { continue }
                    var inside = true
                    for s in sides where s.a * fx + s.b * fy + s.c < keepOff { inside = false; break }
                    guard inside else { continue }
                    // Only the two panels this crease parts.
                    for (i, g) in folds.enumerated() where i != j {
                        let beyond = g.a * fx + g.b * fy + g.c > 0
                        if beyond != (i < j) { inside = false; break }
                    }
                    guard inside else { continue }
                    let k = min(stations - 1, max(0, Int((f.a * fy - f.b * fx - lows[j]) / cell)))
                    let b = min(nb - 1, max(0, Int((d + Double(half) * slice) / slice)))
                    let i = (y * w + x) * 3
                    let base = (k * nb + b) * 3 * levels
                    for ch in 0..<3 {
                        let n = base + ch * levels + Int(px[i + ch]) >> 2
                        if hist[n] < UInt16.max { hist[n] += 1 }
                    }
                    count[k * nb + b] += 1
                }
                y += step
            }
        }
        // The boundary may not come near the next crease.
        var room = reach
        let here = f.a * cx + f.b * cy + f.c
        for (i, g) in folds.enumerated() where i != j {
            room = min(room, ShadingLimits.boundaryRoom * abs(g.a * cx + g.b * cy + g.c - here))
        }
        // Per station: the places the paper allows for the boundary, from and to, pixels.
        var open = [(lo: Double, hi: Double)?](repeating: nil, count: stations)
        for k in 0..<stations {
            // +1: the slice's paper is in the light of the panel before the crease; -1: after.
            var witness = [Int](repeating: 0, count: nb)
            var witnesses = 0
            let u = lows[j] + (Double(k) + 0.5) * cell
            for b in 0..<nb {
                let n = Int(count[k * nb + b])
                guard n >= ShadingLimits.boundaryLeast else { continue }
                let d = (Double(b - half) + 0.5) * slice
                // The point on the crease abreast of the station, then out along the normal.
                let x = -f.c * f.a - u * f.b + d * f.a, y = -f.c * f.b + u * f.a + d * f.b
                var offBefore = 0.0, offAfter = 0.0
                for ch in 0..<3 {
                    let bin = paperBin(hist, base: (k * nb + b) * 3 * levels + ch * levels, bins: levels,
                                       want: Int(Double(n) * ShadingLimits.percentile))
                    let v = Double(bin) * 4 + 2
                    offBefore = max(offBefore, abs(Maths.log(v / max(1, light(j, x, y, ch)))))
                    offAfter = max(offAfter, abs(Maths.log(v / max(1, light(j + 1, x, y, ch)))))
                }
                // Paper in a panel's light, or in its soft shadow, and clearly not in the other's.
                if offBefore <= ShadingLimits.shadowDrop, offAfter - offBefore >= ShadingLimits.checkMargin {
                    witness[b] = 1; witnesses += 1
                } else if offAfter <= ShadingLimits.shadowDrop, offBefore - offAfter >= ShadingLimits.checkMargin {
                    witness[b] = -1; witnesses += 1
                }
            }
            guard witnesses >= ShadingLimits.boundaryWitnesses else { continue }
            // Where to part the slices so that most witnesses lie on their own panel's side:
            // every place that puts fewer than `boundaryWitnesses` more of them on the
            // wrong side than the best place does will do.
            var score = [Int](repeating: 0, count: nb + 1)
            var before = 0, all = 0
            for b in 0..<nb { all += witness[b] }
            for m in 0...nb {
                score[m] = 2 * before - all
                if m < nb { before += witness[m] }
            }
            let enough = (score.max() ?? 0) - 2 * (ShadingLimits.boundaryWitnesses - 1)
            var at = half
            if score[half] < enough {
                // The crease's line will not do: the nearest place that will.
                for o in 1...half {
                    if score[half - o] >= enough { at = half - o; break }
                    if score[half + o] >= enough { at = half + o; break }
                }
            }
            var lo = at, hi = at
            while lo > 0, score[lo - 1] >= enough { lo -= 1 }
            while hi < nb, score[hi + 1] >= enough { hi += 1 }
            open[k] = (Double(lo - half) * slice, Double(hi - half) * slice)
        }
        // A station whose paper fixes the place to within a few slices says where the
        // boundary is. One that leaves it open (the two lights are alike there, or print
        // lies on the paper) says only how far it may go.
        var place = [Double?](repeating: nil, count: stations)
        let tight = Double(2 * ShadingLimits.boundaryWitnesses) * slice
        for k in 0..<stations {
            if let r = open[k], r.hi - r.lo <= tight { place[k] = (r.lo + r.hi) / 2 }
        }
        let fixed = place
        let seen = fixed.compactMap { $0 }.count
        guard seen >= max(3, stations / 4) else { continue }
        // A fold, or the edge of a gutter's shadow, runs the length of the crease and
        // turns slowly; a block of print that happens to be as dark as the next panel's
        // paper pulls the boundary round itself for a short way. So each station takes
        // the middle place of the fixed stations over a long stretch of the crease, and
        // most of them must lie near that, or the crease's line is kept.
        let stretch = max(2, stations / 4)
        var steady = [Double?](repeating: nil, count: stations)
        for k in 0..<stations {
            var near: [Double] = []
            for n in max(0, k - stretch)...min(stations - 1, k + stretch) { if let v = fixed[n] { near.append(v) } }
            if near.count >= 3 { near.sort(); steady[k] = near[near.count / 2] }
        }
        var agree = 0
        for k in 0..<stations {
            if let own = fixed[k], let line = steady[k], abs(own - line) <= tight { agree += 1 }
        }
        guard Double(agree) >= ShadingLimits.boundaryAgree * Double(seen) else { continue }
        // An open station keeps to the steady place as far as its own paper allows.
        for k in 0..<stations {
            if let line = steady[k], let r = open[k], fixed[k] == nil { steady[k] = min(r.hi, max(r.lo, line)) }
        }
        // Stations with nothing to go by lie between their neighbours.
        var most = 0.0
        for k in 0..<stations {
            var v = 0.0
            if let own = steady[k] {
                v = own
            } else {
                var lo: Int?, hi: Int?
                for n in stride(from: k - 1, through: 0, by: -1) where steady[n] != nil { lo = n; break }
                for n in (k + 1)..<max(k + 1, stations) where steady[n] != nil { hi = n; break }
                if let l = lo, let r = hi, let a = steady[l], let b = steady[r] {
                    v = a + (b - a) * Double(k - l) / Double(r - l)
                } else if let l = lo, let a = steady[l] {
                    v = a
                } else if let r = hi, let b = steady[r] {
                    v = b
                }
            }
            v = min(room, max(-room, v))
            out.shift[j * stations + k] = v
            most = max(most, abs(v))
        }
        out.most[j] = most
        out.bent[j] = most > 0
    }
    return out
}
