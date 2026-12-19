import Foundation

// The height of a crease's cusp, measured between the photos of one capture.
//
// The kinks of straight things place a crease well, and say that paper stands off the
// net there. They say little of how high and how far the flanks reach: a kink is the
// height seen through the slant of one sight line, a few points on two paper sides. And
// the paper a cusp holds beyond the net's goes with the square of its height over its
// reach, so a cusp a third too tall draws the page millimetres too long.
//
// Where the phone moved between a capture's photos, print on paper that stands off the
// net shifts between them, by its height times a known factor (ParallaxRelief.swift).
// That names the height of each patch of print directly, a few millimetres apart all
// along the crease, on both flanks. So the cusp's height, its change along the crease,
// the reach of each flank and its shape are fitted to the patches' heights above the net
// as it lies.
//
// One owner of a fold's relief. The smooth sheet of corrections that parallax lays over
// depth also rises at a fold, blurred over its cells. A cusp laid on top of that would
// count the fold twice. So where a cusp is laid, the sheet's corrections are taken back
// out of the depth points within the cusp's reach (`ReliefField.release`), the net
// settles on depth alone there, and all of the fold's relief off the net is the cusp's.

/// One patch of print seen from a crease.
struct CuspReading {
    /// Across the crease on the net (signed as `SheetCrease.frame`) and along it, metres.
    var x: Double
    var v: Double
    /// The paper's height off the net there (toward the net's normal), metres.
    var e: Double
    var sigma: Double
    /// The patch's width across the crease, metres: its height is a mean over this.
    var width: Double
}

/// What the photos say of one cusp.
struct CuspHeight {
    /// Height at the line's own point and its change per metre along, as `SheetCrease`.
    var height: Double
    var slope: Double
    var reach: Double
    var reachOther: Double
    var power: Int
    /// One sigma of the height, metres.
    var sigma: Double
    /// Patches within the flanks' reach, on the side of `reach` and on the other.
    var near: Int
    var nearOther: Int
    /// The share of the patches' scatter off a plain slope that the cusp explains.
    var gain: Double
}

extension SheetMesh {
    /// The place on the net (no creases) under a world point, and the point's height off
    /// the net along the net's normal there.
    func footOnNet(_ p: Vec3) -> (sp: Double, tp: Double, e: Double) {
        var best = 0, bestD = Double.infinity
        for k in nodes.indices {
            let d = (nodes[k] - p).lengthSquared
            if d < bestD { bestD = d; best = k }
        }
        var sp = s0 + Double(best % nx) * spacing, tp = t0 + Double(best / nx) * spacing
        let d = spacing / 2
        for _ in 0..<4 {
            let on = netPointTurned(sp, tp)
            let su = (netPointTurned(sp + d, tp) - netPointTurned(sp - d, tp)) / (2 * d)
            let sv = (netPointTurned(sp, tp + d) - netPointTurned(sp, tp - d)) / (2 * d)
            let r = p - on
            let uu = su.dot(su), uv = su.dot(sv), vv = sv.dot(sv)
            let det = uu * vv - uv * uv
            guard det > 1e-12 else { break }
            let ru = r.dot(su), rv = r.dot(sv)
            let ds = (vv * ru - uv * rv) / det, dt = (uu * rv - uv * ru) / det
            sp += ds; tp += dt
            if abs(ds) + abs(dt) < 1e-7 { break }
        }
        return (sp, tp, (p - netPointTurned(sp, tp)).dot(netNormalTurned(sp, tp)))
    }
}

/// A patch of print set on the net: its place under it, and its height off the net.
struct PatchFoot {
    var sp: Double
    var tp: Double
    var e: Double
    var sigma: Double
    var width: Double
}

func patchFeet(mesh: SheetMesh, patches: [ReliefPatch]) -> [PatchFoot] {
    patches.map { q in
        let f = mesh.footOnNet(q.at)
        return PatchFoot(sp: f.sp, tp: f.tp, e: f.e, sigma: max(0.0002, q.sigma), width: q.width)
    }
}

func cuspReadings(feet: [PatchFoot], crease c: SheetCrease, window: Double) -> [CuspReading] {
    var out: [CuspReading] = []
    for f in feet {
        let g = c.frame(f.sp, f.tp)
        guard abs(g.x) <= window, g.v >= c.lo, g.v <= c.hi else { continue }
        out.append(CuspReading(x: g.x, v: g.v, e: f.e, sigma: f.sigma, width: f.width))
    }
    return out
}

/// Looks over the whole sheet for cusps in the photos' own heights: lines from side to
/// side of the page across which the patches of print stand off the net as paper at a
/// crease does. This needs no kink of a straight thing, only print either side of the
/// crease; `known` are the cusps the kinks already gave, which are not looked for again.
/// `mesh` is the net with no creases laid.
func findCuspsByParallax(mesh: SheetMesh, bounds b: FlatBounds, patches: [ReliefPatch], known: [SheetCrease],
                         options o: CreaseWitnessOptions) -> (creases: [SheetCrease], log: [String]) {
    var out: [SheetCrease] = []
    var log: [String] = []
    var feet = patchFeet(mesh: mesh, patches: patches)
    guard feet.count >= 100 else { return (out, log) }
    for acrossS in [true, false] {
        let lo = acrossS ? b.sMin : b.tMin, hi = acrossS ? b.sMax : b.tMax
        let tLo = acrossS ? b.tMin : b.sMin, tHi = acrossS ? b.tMax : b.sMax
        guard hi - lo >= 0.08, tHi - tLo >= 0.08 else { continue }
        let mid = 0.5 * (tLo + tHi), half = 0.5 * (tHi - tLo)
        func line(_ at: Double, _ tilt: Double) -> SheetCrease {
            let len = (1 + tilt * tilt).squareRoot()
            // A little short of the page's sides, where a patch may be half off the paper.
            return acrossS
                ? SheetCrease(sp: at, tp: mid, alongS: tilt, alongT: 1, height: 0, lo: -(half - 0.006) * len, hi: (half - 0.006) * len, reach: 0.027, power: 1)
                : SheetCrease(sp: mid, tp: at, alongS: 1, alongT: tilt, height: 0, lo: -(half - 0.006) * len, hi: (half - 0.006) * len, reach: 0.027, power: 1)
        }
        func read(_ at: Double, _ tilt: Double, quick: Bool) -> (fit: CuspHeight, z: Double, line: SheetCrease)? {
            let w = min(o.window, at - lo - 0.004, hi - at - 0.004)
            guard w >= 0.025 else { return nil }
            let c = line(at, tilt)
            let r = cuspReadings(feet: feet, crease: c, window: w)
            guard let f = readCuspHeight(r, lo: c.lo, hi: c.hi, reaches: o.reaches, window: w, evenHeight: max(o.evenHeight, 1.0), quick: quick),
                  f.sigma > 0 else { return nil }
            return (f, abs(f.height) / f.sigma, c)
        }
        // Every 5 mm, at a few slants, with few shapes.
        var seen: [(at: Double, tilt: Double, z: Double, h: Double)] = []
        var at = lo + 0.02
        while at <= hi - 0.02 {
            var best: (tilt: Double, z: Double, h: Double)?
            for k in -2...2 {
                let tilt = Double(k) * o.tiltMost / 2
                guard let f = read(at, tilt, quick: true) else { continue }
                if best == nil || f.z > best!.z { best = (tilt, f.z, f.fit.height) }
            }
            if let q = best { seen.append((at, q.tilt, q.z, q.h)) }
            at += 0.005
        }
        seen.sort { $0.z > $1.z }
        var kept: [(at: Double, tilt: Double)] = []
        for q in seen where q.z >= o.cuspPhotoZ && abs(q.h) >= o.cuspMinHeight {
            guard !kept.contains(where: { abs($0.at - q.at) < 0.03 }) else { continue }
            // Not where the kinks already have one.
            let c = line(q.at, q.tilt)
            guard !known.contains(where: { abs($0.alongS * c.alongS + $0.alongT * c.alongT) > 0.7 && abs(c.frame($0.sp, $0.tp).x) < 0.03 }) else { continue }
            kept.append((q.at, q.tilt))
        }
        // The strongest first. What each one found explains is taken out of the heights
        // before the next is read: a fold fitted beside a level and a slope leaves a
        // fainter bend of the other sign a few centimetres either side, which is the
        // same fold seen again and not another.
        for q in kept {
            // The place and the slant again, finely, then every shape.
            var best: (at: Double, tilt: Double, z: Double)?
            for da in -4...4 { for dk in -3...3 {
                let at = q.at + Double(da) * 0.00125, tilt = max(-o.tiltMost, min(o.tiltMost, q.tilt + Double(dk) * o.tiltMost / 8))
                guard let f = read(at, tilt, quick: true) else { continue }
                if best == nil || f.z > best!.z { best = (at, tilt, f.z) }
            } }
            guard let p = best, let f = read(p.at, p.tilt, quick: false) else { continue }
            let a = f.fit.height + f.fit.slope * f.line.lo, e = f.fit.height + f.fit.slope * f.line.hi
            let said = String(format: "%.1f mm along the page's %@ side, %.1f° from square, %+.1f to %+.1f mm off the net, known to %.2f mm, %d and %d patches, %.0f%% of their scatter",
                              (p.at - lo) * 1000, acrossS ? "long" : "short", Maths.atan(p.tilt) * 180 / Double.pi, a * 1000, e * 1000, f.fit.sigma * 1000, f.fit.nearOther, f.fit.near, f.fit.gain * 100)
            guard f.z >= o.cuspPhotoZ, a * e > 0, max(abs(a), abs(e)) >= o.cuspMinHeight, f.fit.gain >= o.cuspPhotoGain,
                  f.fit.near >= o.cuspPhotoPatches, f.fit.nearOther >= o.cuspPhotoPatches, abs(p.tilt) < o.tiltMost - 1e-9 else {
                if o.explain { log.append("creases: (the photos' heights, looked at " + said + ": not believed)") }
                continue
            }
            var c = f.line
            c.slope = max(-o.mostHeight, min(o.mostHeight, e)) - max(-o.mostHeight, min(o.mostHeight, a))
            c.slope /= (c.hi - c.lo)
            c.height = max(-o.mostHeight, min(o.mostHeight, a)) - c.slope * c.lo
            c.reach = f.fit.reach; c.reachOther = f.fit.reachOther; c.power = f.fit.power
            out.append(c)
            for k in feet.indices {
                let g = c.frame(feet[k].sp, feet[k].tp)
                guard g.v >= c.lo, g.v <= c.hi else { continue }
                feet[k].e -= c.lift(x: g.x, v: g.v)
            }
            log.append("creases: between the photos the print stands off the net as paper at a crease does, on a line " + said
                       + String(format: ", bent over %.0f and %.0f mm either side (shape %d): no straight thing showed it; it is laid over the net as a cusp, which holds %.1f mm more paper than a flat net",
                                c.reachOther * 1000, c.reach * 1000, c.power, c.extra(v: 0) * 1000))
        }
    }
    return (out, log)
}

/// The patches about one crease, within `window` either side of it.
func cuspReadings(mesh: SheetMesh, crease c: SheetCrease, patches: [ReliefPatch], window: Double) -> [CuspReading] {
    var out: [CuspReading] = []
    for q in patches {
        let f = mesh.footOnNet(q.at)
        let g = c.frame(f.sp, f.tp)
        guard abs(g.x) <= window, g.v >= c.lo, g.v <= c.hi else { continue }
        out.append(CuspReading(x: g.x, v: g.v, e: f.e, sigma: max(0.0002, q.sigma), width: q.width))
    }
    return out
}

/// Fits a cusp on a given line to the patches' heights off the net: a level, a slope
/// across and one along for what is not the cusp (the net is depth's, and a whole
/// panel's tilt read from parallax is not to be believed), and on that the cusp, its
/// height changing evenly along the crease, each flank with its own reach. A patch is
/// several millimetres wide and reads the mean height over its width, so the shape is
/// fitted through that blur: the cusp's point is taller than any patch saw.
func readCuspHeight(_ r: [CuspReading], lo: Double, hi: Double, reaches: [Double], window: Double,
                    evenHeight: Double = 1.0, quick: Bool = false, steepest: Double = 0.4) -> CuspHeight? {
    let n = r.count
    guard n >= 30, hi > lo else { return nil }
    let half = 0.5 * (hi - lo), mid = 0.5 * (hi + lo)
    let usable = reaches.filter { $0 <= window / 1.25 }
    guard !usable.isEmpty else { return nil }
    var w = r.map { 1 / ($0.sigma * $0.sigma) }
    func blurred(_ q: CuspReading, _ reach: Double, _ other: Double, _ power: Int) -> Double {
        var s = 0.0
        for k in 0..<5 {
            let x = q.x + (Double(k) - 2) * q.width / 5
            s += creaseShape(x, reach: x > 0 ? reach : other, power: power)
        }
        return s / 5
    }
    // Columns: 1, x, v, x·v, then the cusp and the cusp times its place along.
    func solve(_ reach: Double, _ other: Double, _ power: Int, cusp: Bool) -> (sse: Double, th: [Double], own: Double)? {
        let m = cusp ? 6 : 4
        var a = [Double](repeating: 0, count: m * m), b = [Double](repeating: 0, count: m)
        var rows = [[Double]](repeating: [], count: n)
        for i in 0..<n {
            let tau = (r[i].v - mid) / half
            var row = [1, r[i].x / window, tau, r[i].x / window * tau]
            if cusp { let k = blurred(r[i], reach, other, power); row += [k, k * tau] }
            rows[i] = row
            for p in 0..<m {
                b[p] += w[i] * row[p] * r[i].e
                for q in 0..<m { a[p * m + q] += w[i] * row[p] * row[q] }
            }
        }
        let own = cusp ? a[4 * m + 4] : 0
        if cusp { a[5 * m + 5] += evenHeight * a[4 * m + 4] }
        for p in 0..<m { a[p * m + p] += 1e-12 * a[0] + 1e-30 }
        guard let th = solveLinearSystem(a, b, n: m) else { return nil }
        var sse = 0.0
        for i in 0..<n {
            var e = r[i].e
            for p in 0..<m { e -= th[p] * rows[i][p] }
            sse += w[i] * e * e
        }
        return (sse, th, own)
    }
    var best: (sse: Double, th: [Double], own: Double, reach: Double, other: Double, power: Int)?
    // Twice: the second time with the patches that stand far off the first fit counted less.
    for round in 0..<2 {
        best = nil
        for reach in usable { for other in usable where !quick || other == reach { for power in quick ? [1, 2] : [0, 1, 2, 3] {
            guard let s = solve(reach, other, power, cusp: true) else { continue }
            // Paper does not stand off the net steeper than about one in two and a half:
            // a taller, narrower shape is a fit to a few patches, not a fold.
            guard abs(s.th[4]) <= steepest * min(reach, other) else { continue }
            if best == nil || s.sse < best!.sse { best = (s.sse, s.th, s.own, reach, other, power) }
        } } }
        guard let f = best, round == 0 else { break }
        var res = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let tau = (r[i].v - mid) / half
            let k = blurred(r[i], f.reach, f.other, f.power)
            let row = [1, r[i].x / window, tau, r[i].x / window * tau, k, k * tau]
            var e = r[i].e
            for p in 0..<6 { e -= f.th[p] * row[p] }
            res[i] = abs(e) / r[i].sigma
        }
        let knee = max(1.0, 2.5 * 1.4826 * res.sorted()[n / 2])
        for i in 0..<n { w[i] = (res[i] <= knee ? 1 : knee / res[i]) / (r[i].sigma * r[i].sigma) }
    }
    guard let f = best, f.own > 0, let plain = solve(f.reach, f.other, f.power, cusp: false), plain.sse > 0 else { return nil }
    let dof = Double(max(1, n - 6))
    let sigma = (f.sse / dof / f.own).squareRoot()
    var near = 0, nearOther = 0
    for q in r { if q.x > 0, q.x < f.reach { near += 1 } else if q.x <= 0, -q.x < f.other { nearOther += 1 } }
    // Height at the line's own point (v = 0) and per metre along.
    let perMetre = f.th[5] / half
    return CuspHeight(height: f.th[4] - perMetre * mid, slope: perMetre, reach: f.reach, reachOther: f.other, power: f.power,
                      sigma: sigma, near: near, nearOther: nearOther, gain: 1 - f.sse / plain.sse)
}

extension SheetMesh {
    /// How far within the cusps' reach a place on the net is: 1 inside a flank, falling
    /// to none `fade` beyond its end.
    func withinCusps(_ sp: Double, _ tp: Double, fade: Double = 0.008) -> Double {
        var m = 0.0
        for c in creases {
            let g = c.frame(sp, tp)
            guard g.v >= c.lo - fade, g.v <= c.hi + fade else { continue }
            let reach = g.x > 0 ? c.reach : c.reachOther
            m = max(m, max(0, min(1, 1 - (abs(g.x) - reach) / fade)))
        }
        return m
    }
}

extension ReliefField {
    /// Whether the sheet of corrections moves any depth point at all (it is kept level
    /// when the photos are there for the height of creases only).
    var moves: Bool { grid.v.contains { $0 != 0 } }

    /// A depth point the sheet of corrections had moved, with what it added taken back
    /// out within the cusps' reach on `mesh` (the point's place on the net is `sp`, `tp`):
    /// there the fold's relief is the cusp's alone. Returns the point and how far it moved back.
    func released(_ moved: Vec3, sp: Double, tp: Double, mesh: SheetMesh) -> (p: Vec3, back: Double) {
        let m = mesh.withinCusps(sp, tp)
        guard m > 0 else { return (moved, 0) }
        let d = delta(at: moved) * m
        return (moved - frame.n * d, d)
    }
}

/// A second look at the cusps where the photos name heights: each cusp's height, reach
/// and shape are taken from the patches of print about it, on the net as it now lies.
/// A cusp the photos see nothing of is taken off again. Returns what was said, and
/// whether any cusp was changed.
func measureCuspsByParallax(mesh: inout SheetMesh, patches: [ReliefPatch], options o: CreaseWitnessOptions) -> (log: [String], changed: Bool, kept: [(was: Int, read: CuspHeight?)]) {
    var log: [String] = []
    var plain = mesh
    plain.creases = []
    var keep: [SheetCrease] = []
    var read: [(was: Int, read: CuspHeight?)] = []
    var changed = false
    for (n, c) in mesh.creases.enumerated() {
        // No further than most of the way to the next crease that runs the same way.
        var window = o.window
        for (m, d) in mesh.creases.enumerated() where m != n && abs(c.alongS * d.alongS + c.alongT * d.alongT) > 0.7 {
            window = min(window, 0.75 * abs(c.frame(d.sp, d.tp).x))
        }
        let readings = cuspReadings(mesh: plain, crease: c, patches: patches, window: window)
        guard window >= 0.02, let f = readCuspHeight(readings, lo: c.lo, hi: c.hi, reaches: o.reaches, window: window, evenHeight: max(o.evenHeight, 1.0)),
              f.near >= o.cuspPatches, f.nearOther >= o.cuspPatches else {
            // Too little print about the crease for the photos to say: the kinks' word
            // stands only where a height from kinks alone may be laid.
            if o.kinkCusps {
                keep.append(c); read.append((n, nil))
            } else {
                changed = true
            }
            log.append(String(format: "creases: the photos show too little print about the cusp at %.0f, %.0f mm to measure it (%d patches); %@",
                              c.sp * 1000, c.tp * 1000, readings.count, o.kinkCusps ? "it stays as the kinks gave it" : "unmeasured, it is not laid"))
            continue
        }
        let mid = 0.5 * (c.lo + c.hi)
        let at = f.height + f.slope * mid
        let was = c.height + c.slope * mid
        guard at * was > 0, abs(at) >= o.cuspParallaxZ * f.sigma, abs(at) >= o.cuspParallaxLeast else {
            changed = true
            log.append(String(format: "creases: between the photos the print about the cusp at %.0f, %.0f mm stands %+.1f mm off the net (known to %.2f mm, %d and %d patches), where the kinks gave %+.1f mm: not a cusp, and it is taken off",
                              c.sp * 1000, c.tp * 1000, at * 1000, f.sigma * 1000, f.nearOther, f.near, was * 1000))
            continue
        }
        var d = c
        d.arc = []; d.arcCols = 0
        let a = max(-o.mostHeight, min(o.mostHeight, f.height + f.slope * c.lo)), b = max(-o.mostHeight, min(o.mostHeight, f.height + f.slope * c.hi))
        // Never through nothing to the other way up at one end.
        let lowEnd = a * at > 0 ? a : 0.1 * at, highEnd = b * at > 0 ? b : 0.1 * at
        d.slope = (highEnd - lowEnd) / (c.hi - c.lo)
        d.height = lowEnd - d.slope * c.lo
        d.reach = f.reach; d.reachOther = f.reachOther; d.power = f.power
        keep.append(d); read.append((n, f))
        changed = true
        log.append(String(format: "creases: between the photos the print about the cusp at %.0f, %.0f mm stands %.1f to %.1f mm %@ the net (known to %.2f mm; %d and %d patches; %.0f%% of their scatter), bent over %.0f and %.0f mm either side (shape %d), where the kinks gave %.1f mm over %.0f and %.0f mm (shape %d): the photos' measure is taken, and holds %.1f mm more paper than a flat net",
                          c.sp * 1000, c.tp * 1000, abs(lowEnd) * 1000, abs(highEnd) * 1000, at > 0 ? "above" : "below", f.sigma * 1000, f.nearOther, f.near, f.gain * 100,
                          f.reachOther * 1000, f.reach * 1000, f.power, abs(was) * 1000, c.reachOther * 1000, c.reach * 1000, c.power, d.extra(v: mid) * 1000))
    }
    if changed { mesh.creases = keep }
    return (log, changed, read)
}

/// The reports of the cusps `measureCuspsByParallax` kept, in its order, each with the
/// photos' vote where they measured it.
func cuspReportsKept(_ reports: [CreaseWitnessReport], _ kept: [(was: Int, read: CuspHeight?)]) -> [CreaseWitnessReport] {
    kept.compactMap { k -> CreaseWitnessReport? in
        guard k.was < reports.count else { return nil }
        var r = reports[k.was]
        if let f = k.read {
            r.votes.append(CreaseVote(witness: "parallax", offsetMM: 0, sigmaMM: (f.sigma * 1e5).rounded() / 100, strength: (f.gain * 1000).rounded() / 1000))
            r.reachMM = (f.reachOther * 1e4).rounded() / 10
        }
        return r
    }
}

/// Measured cusps only (`CreaseWitnessOptions.kinkCusps` off): the creases the kinks
/// placed, each measured between the photos on the net as it lies before any is laid;
/// those the photos cannot measure are dropped. With no photos that name heights,
/// none is kept.
func measuredKinkCusps(mesh: SheetMesh, found: CuspSearch, relief: ReliefField?, options o: CreaseWitnessOptions) -> (search: CuspSearch, log: [String]) {
    guard !found.creases.isEmpty else { return (found, []) }
    guard let rel = relief, rel.namesHeights else {
        return (CuspSearch(), [String(format: "creases: the kinks place %d crease%@, but no photos can measure a height: none is laid", found.creases.count, found.creases.count == 1 ? "" : "s")])
    }
    var probe = mesh
    probe.creases = found.creases
    let said = measureCuspsByParallax(mesh: &probe, patches: rel.patches, options: o)
    guard said.changed else { return (found, said.log) }
    var out = found
    out.creases = probe.creases
    out.reports = cuspReportsKept(found.reports, said.kept)
    return (out, said.log)
}
