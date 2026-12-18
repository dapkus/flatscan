import Foundation

// A crease as the paper keeps it, laid on the net.
//
// Paper that was folded flat and opened again does not lie as two planes that meet. At
// the crease it keeps a sharp set, and either side of it the paper springs back to the
// panel's own lie over a few centimetres, steepest at the crease: seen across the
// crease, a cusp, several millimetres tall. The depth sensor does not show it (its dense
// picture is filled in between sparse dots, and a cusp between dots is filled in flat),
// so the net, settled on depth, runs straight underneath.
//
// Two things then go wrong in the flat picture. The paper along the cusp is longer than
// the net under it, by millimetres, and most of that within a centimetre of the crease:
// print there is drawn squeezed, and everything beyond is drawn that much too near (the
// step at the fold). And paper that stands off the net is seen along a slanted sight
// line in the wrong place.
//
// A net of nodes every few millimetres cannot hold a cusp. So the cusp is not given to
// the net: it is kept as what it is, a line on the sheet with a height, a reach and a
// shape, and laid over the net exactly. The paper's flat coordinates are measured along
// the cusp; the net's along its chord.

/// One crease: a straight line on the net's turned flat sheet, and the paper's height
/// off the net across it.
public struct SheetCrease: Equatable, Codable {
    /// A point of the line, and the unit direction along it (net's turned coordinates).
    public var sp: Double
    public var tp: Double
    public var alongS: Double
    public var alongT: Double
    /// The paper's height off the net at the crease, at that point (toward the net's
    /// normal, which faces the camera, positive), meters, and its change per meter along.
    public var height: Double
    public var slope: Double
    /// The line counts from `lo` to `hi` along itself from the point, meters; beyond,
    /// the height is as at the nearer end.
    public var lo: Double
    public var hi: Double
    /// The paper is bent out to this far across the net, meters: on the side the line's
    /// direction turned a quarter clockwise points to (`reach`), and on the other.
    public var reach: Double
    public var reachOther: Double
    /// 1: straight flanks; 2: bent evenly; 3: bent most near the crease (see `creaseShape`).
    public var power: Int
    /// Paper along the cusp beyond the net's own, measured on the net as it lies (see
    /// `SheetMesh.measureCreases`): rows along the crease, columns across it, from the
    /// crease outward. Empty: the net is taken as flat under the cusp.
    var arc: [Double] = []
    var arcCols = 0
    var arcLeft = 0
    var arcStep = 0.0005
    var arcV0 = 0.0
    var arcDv = 0.006
    public init(sp: Double, tp: Double, alongS: Double, alongT: Double, height: Double, slope: Double = 0,
                lo: Double, hi: Double, reach: Double, reachOther: Double? = nil, power: Int) {
        let len = max(1e-12, (alongS * alongS + alongT * alongT).squareRoot())
        self.sp = sp; self.tp = tp; self.alongS = alongS / len; self.alongT = alongT / len
        self.height = height; self.slope = slope; self.lo = lo; self.hi = hi; self.reach = reach; self.reachOther = reachOther ?? reach; self.power = power
    }

    /// Across the crease (signed) and along it, from the line's point.
    @inline(__always) func frame(_ s: Double, _ t: Double) -> (x: Double, v: Double) {
        let ds = s - sp, dt = t - tp
        return (ds * alongT - dt * alongS, ds * alongS + dt * alongT)
    }
    @inline(__always) func heightAt(_ v: Double) -> Double { height + slope * max(lo, min(hi, v)) }

    /// The paper's height off the net at `x` across the net from the crease.
    @inline(__always) func lift(x: Double, v: Double) -> Double { heightAt(v) * creaseShape(x, reach: x > 0 ? reach : reachOther, power: power) }

    /// How steeply the paper leaves the net at `a` ≥ 0 across (the size of the slope),
    /// on a flank that reaches `reach`.
    @inline(__always) private func steep(_ a: Double, _ h: Double, _ reach: Double) -> Double {
        let u = 1 - a / reach
        guard u > 0 else { return 0 }
        let k = Double(power) * h / reach
        switch power {
        case 0: return creaseDecay * h / reach * Maths.exp(-creaseDecay * a / reach) / (1 - creaseDecayEnd)
        case 1: return k
        case 2: return k * u
        default: return k * u * u
        }
    }

    /// Paper along a flank from the crease to `ax` ≥ 0 across the net.
    private func flank(_ ax: Double, _ h: Double, _ reach: Double) -> Double {
        let inside = min(ax, reach)
        // Gauss–Legendre, six points, over the bent part: in three pieces, for the
        // slope is all near the crease when the flank dies away.
        let nodes = [0.2386191860831969, 0.6612093864662645, 0.9324695142031521]
        let weights = [0.4679139345726910, 0.3607615730481386, 0.1713244923791704]
        var len = ax - inside
        var from = 0.0
        for cut in [0.1 * reach, 0.35 * reach, reach] {
            let to = min(inside, cut)
            guard to > from else { break }
            var sum = 0.0
            for q in 0..<3 {
                for sign in [-1.0, 1.0] {
                    let g = steep(from + 0.5 * (to - from) * (1 + sign * nodes[q]), h, reach)
                    sum += weights[q] * (1 + g * g).squareRoot()
                }
            }
            len += 0.5 * (to - from) * sum
            from = to
        }
        return len
    }

    /// Paper along the cusp from the crease to `x` across the net (signed like `x`).
    func paper(x: Double, v: Double) -> Double {
        if arcCols > 1 { return x + measured(x, v).d }
        let h = heightAt(v)
        guard h != 0 else { return x }
        return x < 0 ? -flank(-x, h, reachOther) : flank(x, h, reach)
    }

    /// The reverse: where across the net the paper `u` along the cusp from the crease lies.
    func net(u: Double, v: Double) -> Double {
        if arcCols > 1 {
            var x = u
            for _ in 0..<8 {
                let m = measured(x, v)
                let step = (x + m.d - u) / max(0.2, 1 + m.rate)
                x -= step
                if abs(step) < 1e-8 { break }
            }
            return x
        }
        let h = heightAt(v)
        guard h != 0 else { return u }
        let au = abs(u), r = u > 0 ? reach : reachOther
        let whole = flank(r, h, r)
        if au >= whole { return u < 0 ? -(au - (whole - r)) : au - (whole - r) }
        var x = au * r / whole
        for _ in 0..<8 {
            let g = steep(x, h, r)
            let step = (flank(x, h, r) - au) / (1 + g * g).squareRoot()
            x = max(0, min(r, x - step))
            if abs(step) < 1e-8 { break }
        }
        return u < 0 ? -x : x
    }

    /// The measured paper beyond the net's own from the crease to `x` across, and how
    /// fast it grows there.
    @inline(__always) private func measured(_ x: Double, _ v: Double) -> (d: Double, rate: Double) {
        let rows = arc.count / arcCols
        let fr = max(0, min(Double(rows - 1), (v - arcV0) / arcDv))
        let r0 = min(rows - 1, Int(fr)), r1 = min(rows - 1, r0 + 1)
        let b = fr - Double(r0)
        let fc = Double(arcLeft) + x / arcStep
        guard fc > 0 else { return (arc[r0 * arcCols] * (1 - b) + arc[r1 * arcCols] * b, 0) }
        guard fc < Double(arcCols - 1) else { return (arc[r0 * arcCols + arcCols - 1] * (1 - b) + arc[r1 * arcCols + arcCols - 1] * b, 0) }
        let c0 = Int(fc), a = fc - Double(c0)
        let lo = arc[r0 * arcCols + c0] * (1 - b) + arc[r1 * arcCols + c0] * b
        let hi = arc[r0 * arcCols + c0 + 1] * (1 - b) + arc[r1 * arcCols + c0 + 1] * b
        return (lo + (hi - lo) * a, (hi - lo) / arcStep)
    }

    /// Paper the cusp holds beyond the net's own, across the whole crease, at `v` along it.
    public func extra(v: Double) -> Double { paper(x: reach, v: v) - reach - paper(x: -reachOther, v: v) - reachOther }
}

extension SheetMesh {
    /// The net's normal at turned flat coordinates, from the tangents of the cell with
    /// its neighbours' (so it does not jump from cell to cell under a cusp several
    /// cells wide).
    @inline(__always) func netNormalTurned(_ sp: Double, _ tp: Double) -> Vec3 {
        let d = spacing
        let su = netPointTurned(sp + d, tp) - netPointTurned(sp - d, tp)
        let sv = netPointTurned(sp, tp + d) - netPointTurned(sp, tp - d)
        return su.cross(sv).normalized
    }

    /// Measures each crease's paper on the net as it now lies. Where the net is itself
    /// bent under a cusp, the paper standing off it is longer or shorter than the cusp's
    /// own shape says, by its height times the net's turn: as much as the cusp's own
    /// length. So the length is taken along the paper in space, from the crease outward
    /// on lines across it, less the net's own under it.
    ///
    /// With `keepMean`, the paper is also kept, on average over the sheet, at the net's
    /// own distance from the camera. The net is depth's best lie: stiff, so it cuts
    /// across a fold, but not on the whole nearer or further than the paper. A straight
    /// thing's kink shows how paper stands off the net relative to the paper either
    /// side, never the level; and paper laid only below the net at every fold would be
    /// on average further away, and all of the page drawn that much larger (a percent
    /// for 3 mm at arm's length). So what the cusps take below the net, the whole sheet
    /// gets back above it, evenly.
    ///
    /// No strip of the picture is drawn more than `mostStretch` wider across a crease
    /// than the net alone would draw it. A cusp's paper is spread along its flanks, a
    /// few percent at most; paper measured into a narrow strip at the crease (where the
    /// net turns under a tall cusp) would open a blank gap in the picture there, which
    /// no photo showed. What is over the limit is not laid.
    mutating func measureCreases(keepMean: Bool = false, netTurn: Double = 1, mostStretch: Double = .infinity) {
        creaseLevel = 0
        if keepMean, !creases.isEmpty {
            var sum = 0.0
            for j in 0..<ny { for i in 0..<nx { sum += creaseLift(net: s0 + Double(i) * spacing, t0 + Double(j) * spacing) } }
            creaseLevel = -sum / Double(nx * ny)
        }
        for n in creases.indices {
            var c = creases[n]
            c.arc = []; c.arcCols = 0
            let step = c.arcStep
            let left = Int((c.reachOther / step).rounded(.up)), right = Int((c.reach / step).rounded(.up))
            let cols = left + right + 1
            let rows = max(2, Int(((c.hi - c.lo) / c.arcDv).rounded(.up)) + 1)
            let dv = (c.hi - c.lo) / Double(rows - 1)
            var table = [Double](repeating: 0, count: rows * cols)
            var more = [Double](repeating: 0, count: cols - 1)
            for r in 0..<rows {
                let v = c.lo + Double(r) * dv
                var lastNet = Vec3(0, 0, 0), lastPaper = Vec3(0, 0, 0), lastLift = 0.0
                for i in 0..<cols {
                    let x = Double(i - left) * step
                    let s = c.sp + x * c.alongT + v * c.alongS, t = c.tp - x * c.alongS + v * c.alongT
                    let on = netPointTurned(s, t)
                    let e = c.lift(x: x, v: v)
                    let paper = e == 0 ? on : on + netNormalTurned(s, t) * e
                    if i > 0 {
                        // `netTurn` is the share taken of what the net's own bend under
                        // the cusp adds or takes away; the rest is the cusp on a flat net.
                        let lies = (paper - lastPaper).length - (on - lastNet).length
                        let flat = (step * step + (e - lastLift) * (e - lastLift)).squareRoot() - step
                        more[i - 1] = max(-mostStretch * step, min(mostStretch * step, netTurn * lies + (1 - netTurn) * flat))
                    }
                    lastNet = on; lastPaper = paper; lastLift = e
                }
                var sum = 0.0
                for i in left..<(cols - 1) { sum += more[i]; table[r * cols + i + 1] = sum }
                sum = 0
                for i in stride(from: left - 1, through: 0, by: -1) { sum -= more[i]; table[r * cols + i] = sum }
            }
            c.arc = table; c.arcCols = cols; c.arcLeft = left; c.arcV0 = c.lo; c.arcDv = dv
            creases[n] = c
        }
    }

    /// The paper's own turned flat coordinates of a place on the net.
    public func paperTurned(fromNet sp: Double, _ tp: Double) -> (sp: Double, tp: Double) {
        var s = sp, t = tp
        for c in creases {
            let f = c.frame(sp, tp)
            let d = c.paper(x: f.x, v: f.v) - f.x
            s += d * c.alongT; t -= d * c.alongS
        }
        return (s, t)
    }

    /// The place on the net under the paper at its own turned flat coordinates.
    public func netTurned(fromPaper sp: Double, _ tp: Double) -> (sp: Double, tp: Double) {
        guard !creases.isEmpty else { return (sp, tp) }
        var s = sp, t = tp
        for _ in 0..<6 {
            var ds = 0.0, dt = 0.0
            for c in creases {
                let f = c.frame(s, t)
                let d = c.paper(x: f.x, v: f.v) - f.x
                ds += d * c.alongT; dt -= d * c.alongS
            }
            let ns = sp - ds, nt = tp - dt
            let moved = abs(ns - s) + abs(nt - t)
            s = ns; t = nt
            if moved < 2e-7 { break }
        }
        return (s, t)
    }

    /// The creases' height off the net at a place on the net.
    @inline(__always) func creaseLift(net sp: Double, _ tp: Double) -> Double {
        var e = creaseLevel
        for c in creases { let f = c.frame(sp, tp); e += c.lift(x: f.x, v: f.v) }
        return e
    }

    /// The paper at its own turned flat coordinates: the net under it, raised along the
    /// net's normal by the creases' height there.
    func creasedPointTurned(_ sp: Double, _ tp: Double) -> Vec3 {
        let q = netTurned(fromPaper: sp, tp)
        let e = creaseLift(net: q.sp, q.tp)
        guard e != 0 else { return netPointTurned(q.sp, q.tp) }
        let fx = (q.sp - s0) / spacing, fy = (q.tp - t0) / spacing
        let i = max(0, min(nx - 2, Int(fx.rounded(.down)))), j = max(0, min(ny - 2, Int(fy.rounded(.down))))
        let a = fx - Double(i), b = fy - Double(j)
        let k = j * nx + i
        let p00 = nodes[k], p10 = nodes[k + 1], p01 = nodes[k + nx], p11 = nodes[k + nx + 1]
        let on = p00 * ((1 - a) * (1 - b)) + p10 * (a * (1 - b)) + p01 * ((1 - a) * b) + p11 * (a * b)
        return on + netNormalTurned(q.sp, q.tp) * e
    }

    /// Where a sight line from `eye` along `ray` meets the paper, in the paper's turned
    /// flat coordinates, starting the search at (`sp`, `tp`).
    func meet(eye: Vec3, ray d: Vec3, from sp: Double, _ tp: Double) -> (sp: Double, tp: Double) {
        var sp = sp, tp = tp
        let h = spacing, sHigh = s0 + Double(nx - 1) * h, tHigh = t0 + Double(ny - 1) * h
        // The paper may reach a little beyond the net's own coordinates.
        let more = creases.reduce(0.0) { $0 + max($1.extra(v: $1.lo), $1.extra(v: $1.hi)) }
        for _ in 0..<5 {
            let on = pointTurned(sp, tp)
            let e = 0.25 * h
            let su = (pointTurned(sp + e, tp) - pointTurned(sp - e, tp)) / (2 * e)
            let sv = (pointTurned(sp, tp + e) - pointTurned(sp, tp - e)) / (2 * e)
            let r = on - eye
            let pr = r - d * r.dot(d), pu = su - d * su.dot(d), pv = sv - d * sv.dot(d)
            let uu = pu.dot(pu), uv = pu.dot(pv), vv = pv.dot(pv)
            let det = uu * vv - uv * uv
            guard det > 1e-9 else { break }
            let ru = -pu.dot(pr), rv = -pv.dot(pr)
            var ds = (vv * ru - uv * rv) / det, dt = (uu * rv - uv * ru) / det
            let len = (ds * ds + dt * dt).squareRoot()
            if len > 1.5 * h { ds *= 1.5 * h / len; dt *= 1.5 * h / len }
            sp = max(s0 - more, min(sHigh + more, sp + ds)); tp = max(t0 - more, min(tHigh + more, tp + dt))
            if len < 1e-6 { break }
        }
        return (sp, tp)
    }
}

// MARK: - Finding the cusps

/// What the straight things say of the creases, for one of the two ways a crease may run.
struct CuspFamily {
    /// True: the creases cross the things that run along s′ (they lie along t′).
    var acrossS: Bool
    var samples: [KinkSample]
    /// For each sample, how far along its own line the point moves for paper standing
    /// off the net: by −along · height.
    var along: [Double]
    /// The page's reach across the creases and along them, turned coordinates.
    var lo: Double, hi: Double, tLo: Double, tHi: Double
    /// Which of the guides are the paper's own sides.
    var sides: Set<Int>
}

/// The traced points of the straight things that run one way, in the net's turned flat
/// coordinates (for the things along t′, with the two coordinates changed over, so that
/// "s" is always along the thing and across the creases it may cross).
func cuspFamily(mesh: SheetMesh, bounds b: FlatBounds, guides: [MeshGuide], acrossS: Bool, options o: CreaseWitnessOptions) -> CuspFamily {
    var fam = CuspFamily(acrossS: acrossS, samples: [], along: [], lo: acrossS ? b.sMin : b.tMin, hi: acrossS ? b.sMax : b.tMax,
                         tLo: acrossS ? b.tMin : b.sMin, tHi: acrossS ? b.tMax : b.sMax, sides: [])
    let d = mesh.spacing / 2
    for (gi, g) in guides.enumerated() where g.alongS == acrossS && (g.kind == .side || g.kind == .print) && g.rays.count >= 8 {
        if g.kind == .side { fam.sides.insert(gi) }
        for i in g.rays.indices {
            let su = (mesh.pointTurned(g.sp[i] + d, g.tp[i]) - mesh.pointTurned(g.sp[i] - d, g.tp[i])) / (2 * d)
            let sv = (mesh.pointTurned(g.sp[i], g.tp[i] + d) - mesh.pointTurned(g.sp[i], g.tp[i] - d)) / (2 * d)
            let nrm = su.cross(sv).normalized
            let dn = g.rays[i].dot(nrm)
            guard abs(dn) > 0.2 else { continue }
            let ls = g.rays[i].dot(su) / (su.dot(su) * dn), lt = g.rays[i].dot(sv) / (sv.dot(sv) * dn)
            fam.samples.append(KinkSample(s: acrossS ? g.sp[i] : g.tp[i], t: acrossS ? g.tp[i] : g.sp[i],
                                          off: acrossS ? g.tp[i] : g.sp[i], lever: acrossS ? lt : ls,
                                          sigma: g.kind == .side ? o.sideSigma : o.printSigma, guide: gi))
            fam.along.append(acrossS ? ls : lt)
        }
    }
    return fam
}

struct CuspSearch {
    var creases: [SheetCrease] = []
    var reports: [CreaseWitnessReport] = []
    var log: [String] = []
}

/// Is this fit of the kinks a cusp to be believed? The flat page's guard: a page with no
/// crease has straight sides, and whatever is read into their wobble fails one of these.
func cuspBelieved(_ f: KinkFit, family fam: CuspFamily, least: Double, gain: Double, print: Bool = true, options o: CreaseWitnessOptions) -> Bool {
    cuspDoubt(f, family: fam, least: least, gain: gain, print: print, options: o) == nil
}

/// Why a fit of the kinks is not believed to be a cusp; nil when it is.
func cuspDoubt(_ f: KinkFit, family fam: CuspFamily, least: Double, gain: Double, print: Bool = true, options o: CreaseWitnessOptions) -> String? {
    let a = f.heightAt(t: fam.tLo), b = f.heightAt(t: fam.tHi)
    guard f.gain >= gain else { return String(format: "explains %.0f%% of the bend", f.gain * 100) }
    guard !print || 1 - (1 - f.gain) >= f.bowGain + o.overBow else { return String(format: "an even bow explains as much (%.0f%% to its %.0f%%)", f.bowGain * 100, f.gain * 100) }
    guard a * b > 0 else { return "up at one end and down at the other" }
    guard max(abs(a), abs(b)) >= least else { return String(format: "only %.1f mm", max(abs(a), abs(b)) * 1000) }
    guard f.heightSigma > 0, abs(f.height) >= o.cuspZ * f.heightSigma else { return String(format: "%.1f times its uncertainty", abs(f.height) / max(1e-9, f.heightSigma)) }
    // Both of the paper's sides, each alone, the same way up.
    let sides = f.each.filter { fam.sides.contains($0.guide) }
    guard sides.count >= 2 else { return "fewer than two sides read" }
    for q in sides where !(q.height * f.height > 0 && abs(q.height) >= o.cuspEachSide * abs(f.height)) {
        return String(format: "a side alone shows %+.1f mm of %+.1f", q.height * 1000, f.height * 1000)
    }
    // And something printed between them: the sides alone curl and lift at a page's edge
    // with no crease there at all.
    guard !print || f.each.contains(where: { !fam.sides.contains($0.guide) && $0.height * f.height > 0 && abs($0.height) >= o.cuspEachSide * abs(f.height) }) else {
        return "no print between the sides shows it (" + f.each.filter { !fam.sides.contains($0.guide) }.map { String(format: "%+.1f", $0.height * 1000) }.joined(separator: ", ") + ")"
    }
    return nil
}

/// Looks over the whole sheet for creases that stand off the net as cusps: places where
/// the paper's two sides (and any print that runs the same way) are kinked as paper
/// standing off the net would kink them, on a line from side to side. `mesh` is the net
/// with no creases laid on it yet, and `guides` as traced on it.
func findCusps(mesh: SheetMesh, bounds: FlatBounds, guides: [MeshGuide], options o: CreaseWitnessOptions) -> CuspSearch {
    var out = CuspSearch()
    for acrossS in [true, false] {
        let fam = cuspFamily(mesh: mesh, bounds: bounds, guides: guides, acrossS: acrossS, options: o)
        guard fam.sides.count >= 2, fam.hi - fam.lo >= 0.08 else { continue }
        var opt = o
        opt.tiltMost = o.tiltMost; opt.tiltStep = 0.025; opt.tiltFine = true; opt.unevenFlanks = true; opt.decayFlanks = true
        opt.evenHeight = max(o.evenHeight, 1.0)
        // Each place in turn, alone, in a window about it.
        var found: [KinkFit] = []
        var held = false
        var look = opt
        look.band = o.cuspEvery / 2 + 0.003
        var c = fam.lo + 0.03
        while c <= fam.hi - 0.03 {
            defer { c += o.cuspEvery }
            let w = min(o.window, c - fam.lo - 0.004, fam.hi - c - 0.004)
            guard w >= 0.025, let f = fitKinks(samples: fam.samples, near: [c], lo: c - w, hi: c + w, options: look)[0] else {
                if o.explain { out.log.append(String(format: "creases: (looked %@ at %.0f mm: nothing to read)", acrossS ? "along the long side" : "along the short side", (c - fam.lo) * 1000)) }
                continue
            }
            let doubt = cuspDoubt(f, family: fam, least: o.cuspMinHeight, gain: o.kinkGain, options: o)
            if o.explain {
                out.log.append(String(format: "creases: (looked %@ at %.0f mm: best at %.1f mm, %.1f°, %+.1f mm, reach %.0f/%.0f shape %d, gain %.0f%%, z %.1f; each %@: %@)",
                                      acrossS ? "along the long side" : "along the short side", (c - fam.lo) * 1000, (f.at - fam.lo) * 1000, Maths.atan(f.tilt) * 180 / Double.pi, f.height * 1000,
                                      f.reach * 1000, (f.reachHi ?? f.reach) * 1000, f.power, f.gain * 100, abs(f.height) / max(1e-9, f.heightSigma),
                                      String(format: "(bow %.0f%%) ", f.bowGain * 100) + f.each.map { String(format: "%@%+.1f", fam.sides.contains($0.guide) ? "s" : "p", $0.height * 1000) }.joined(separator: " "), doubt ?? "believed"))
            }
            guard doubt == nil else { continue }
            // A line well off square needs agreeing evidence: print kinked with the
            // sides, and the two sides alike. Without it, it is fitted held near square.
            if abs(f.tilt) > o.squareTilt {
                let sides = f.each.filter { fam.sides.contains($0.guide) }.map { abs($0.height) }
                let alike = (sides.min() ?? 0) >= o.skewSides * (sides.max() ?? 1)
                let printed = f.each.contains { !fam.sides.contains($0.guide) && $0.height * f.height > 0 && abs($0.height) >= o.cuspEachSide * abs(f.height) }
                if !(alike && printed) {
                    var heldLook = look
                    heldLook.tiltMost = o.squareTilt; heldLook.tiltStep = o.squareTilt / 2
                    let g = fitKinks(samples: fam.samples, near: [c], lo: c - w, hi: c + w, options: heldLook)[0]
                    let why = g.map { cuspDoubt($0, family: fam, least: o.cuspMinHeight, gain: o.kinkGain, options: o) } ?? "nothing to read"
                    if o.explain {
                        out.log.append(String(format: "creases: (the line at %.0f mm is %.1f° off square on %@: held to %.1f°, %@)", (f.at - fam.lo) * 1000, Maths.atan(f.tilt) * 180 / Double.pi,
                                              printed ? "sides that differ" : "the sides alone", Maths.atan(o.squareTilt) * 180 / Double.pi, why ?? "still believed"))
                    }
                    guard let g = g, why == nil else { continue }
                    held = true
                    found.append(g)
                    continue
                }
            }
            found.append(f)
        }
        // One for each place: the strongest first, and none within 25 mm of one kept.
        found.sort { $0.gain * abs($0.height) > $1.gain * abs($1.height) }
        var kept: [KinkFit] = []
        let mid = 0.5 * (fam.tLo + fam.tHi)
        func place(_ f: KinkFit) -> Double { f.at + f.tilt * (mid - f.tMid) }
        for f in found where !kept.contains(where: { abs(place($0) - place(f)) < 0.025 }) { kept.append(f) }
        kept.sort { place($0) < place($1) }
        guard !kept.isEmpty else { continue }
        // All together, each straight thing keeping one straight line from end to end.
        var samples = fam.samples
        var fits: [KinkFit] = []
        var near = kept.map(place)
        var fine = opt
        fine.band = 0.005
        if held { fine.tiltMost = o.squareTilt; fine.tiltStep = o.squareTilt / 2 }
        var ways = kept.map { $0.height }
        for round in 0..<4 {
            var dropped = Set<Int>()
            let lo = max(fam.lo, near[0] - 2.2 * o.window), hi = min(fam.hi, near[near.count - 1] + 2.2 * o.window)
            let all = fitKinks(samples: samples, near: near, lo: lo, hi: hi, options: fine)
            var good: [KinkFit] = []
            for (n, f) in all.enumerated() {
                // The same way up as when it was looked at alone, and not on the last slant tried.
                if let f = f, cuspBelieved(f, family: fam, least: o.cuspMinHeight, gain: o.kinkGain, print: false, options: o),
                   f.height * ways[n] > 0, held || abs(f.tilt) < opt.tiltMost - 1e-9 { good.append(f) } else {
                    dropped.insert(n)
                    if o.explain {
                        out.log.append("creases: (all together, round \(round), the one near " + String(format: "%.0f mm", (near[n] - fam.lo) * 1000) + " is dropped: "
                                       + (f.map { g in cuspDoubt(g, family: fam, least: o.cuspMinHeight, gain: o.kinkGain, print: false, options: o)
                                           ?? (g.height * ways[n] > 0 ? String(format: "on the last slant tried (%.1f°)", Maths.atan(g.tilt) * 180 / Double.pi) : "the other way up") } ?? "nothing to read") + ")")
                    }
                }
            }
            ways = ways.enumerated().filter { !dropped.contains($0.offset) }.map { $0.element }
            fits = good
            guard !good.isEmpty else { break }
            if good.count < near.count { near = good.map { $0.at + $0.tilt * (mid - $0.tMid) }; continue }
            if round >= 2 { break }
            // Paper that stands off the net is also seen further along its line: each
            // point is put back where it belongs along, and the creases placed again.
            near = good.map { $0.at + $0.tilt * (mid - $0.tMid) }
            for i in samples.indices {
                var s = fam.samples[i].s
                for _ in 0..<2 {
                    var e = 0.0
                    for f in good { e += f.lift(s: s, t: samples[i].t) }
                    s = fam.samples[i].s + fam.along[i] * e
                }
                samples[i].s = s
            }
        }
        // With no photos to measure them, the cusps take the shape real folds have on a
        // net (see `CreaseWitnessOptions.kinkShapePrior`), and their heights are solved
        // again in that shape.
        let most = o.kinkShapePrior ? min(o.mostHeight, o.mostKinkHeight) : o.mostHeight
        if o.kinkShapePrior, !fits.isEmpty {
            for _ in 0..<3 {
                let places = fits.map { $0.at + $0.tilt * (mid - $0.tMid) }
                let lo = max(fam.lo, (places.min() ?? fam.lo) - 2.2 * o.window), hi = min(fam.hi, (places.max() ?? fam.hi) + 2.2 * o.window)
                let shape = fits.map { f -> (reach: Double, reachHi: Double?, power: Int)? in
                    let r = max(o.reachLeast, min(o.reachMost, o.reachPerHeight * min(most, abs(f.height))))
                    return (r, r, 1)
                }
                let again = fitKinks(samples: samples, near: places, lo: lo, hi: hi, fixed: fits.map { Optional(($0.at, $0.tilt)) }, shape: shape, options: fine)
                guard again.allSatisfy({ $0 != nil }) else { break }
                for n in fits.indices where again[n]!.height * fits[n].height > 0 { fits[n] = again[n]! }
            }
        }
        for (n, f) in fits.enumerated() {
            let at = f.at + f.tilt * (mid - f.tMid)
            let a = max(-most, min(most, f.heightAt(t: fam.tLo))), b = max(-most, min(most, f.heightAt(t: fam.tHi)))
            let half = max(1e-6, 0.5 * (fam.tHi - fam.tLo))
            // The line: through (at, mid), slanting `tilt` across for each meter along.
            let len = (1 + f.tilt * f.tilt).squareRoot()
            let crease = acrossS
                ? SheetCrease(sp: at, tp: mid, alongS: f.tilt, alongT: 1, height: 0.5 * (a + b), slope: 0.5 * (b - a) / (half * len),
                              lo: -half * len, hi: half * len, reach: f.reachHi ?? f.reach, reachOther: f.reach, power: f.power)
                : SheetCrease(sp: mid, tp: at, alongS: 1, alongT: f.tilt, height: 0.5 * (a + b), slope: 0.5 * (b - a) / (half * len),
                              lo: -half * len, hi: half * len, reach: f.reach, reachOther: f.reachHi ?? f.reach, power: f.power)
            out.creases.append(crease)
            var report = CreaseWitnessReport(index: out.creases.count, depthAtMM: -1, atMM: ((at - fam.lo) * 1e4).rounded() / 10,
                                             votes: [CreaseVote(witness: "kink", offsetMM: 0, sigmaMM: (f.sigma * 1e5).rounded() / 100, strength: (f.gain * 1000).rounded() / 1000)],
                                             placedBy: ["kink"])
            report.heightMM = [(a * 1e5).rounded() / 100, (b * 1e5).rounded() / 100]
            report.reachMM = (f.reach * 1e4).rounded() / 10
            report.applied = true
            out.reports.append(report)
            out.log.append(String(format: "creases: the paper's sides%@ are kinked on a line %.1f mm along the page's %@ side, %.1f° from square to it, as over paper that stands %.1f to %.1f mm %@ the net, bent over %.0f and %.0f mm either side (shape %d; %.0f%% of their bend, %.0f times its uncertainty; %d of %d): depth does not show it; it is laid over the net as a cusp, which holds %.1f mm more paper than the net under it",
                                  f.guides > 2 ? " and print" : "", (at - fam.lo) * 1000, acrossS ? "long" : "short", Maths.atan(f.tilt) * 180 / Double.pi,
                                  abs(a) * 1000, abs(b) * 1000, f.height > 0 ? "above" : "below", f.reach * 1000, (f.reachHi ?? f.reach) * 1000, f.power, f.gain * 100,
                                  abs(f.height) / max(1e-9, f.heightSigma), n + 1, fits.count, crease.extra(v: 0) * 1000)
                           + "; each alone: " + f.each.map { String(format: "%@%.1f", fam.sides.contains($0.guide) ? "side " : "print ", $0.height * 1000) }.joined(separator: ", "))
        }
    }
    return out
}

/// A second look, with the cusps laid on: what height the straight things still show at
/// each (they were traced again, on the paper as it now lies), added to it.
func refineCusps(mesh: inout SheetMesh, bounds: FlatBounds, guides: [MeshGuide], options o: CreaseWitnessOptions) -> [String] {
    var log: [String] = []
    var plain = mesh
    plain.creases = []
    for acrossS in [true, false] {
        let idx = mesh.creases.indices.filter { (abs(mesh.creases[$0].alongT) > abs(mesh.creases[$0].alongS)) == acrossS }
        guard !idx.isEmpty else { continue }
        // The guides' places are the paper's; the net's own coordinates are under them.
        var under = guides
        for gi in under.indices { for i in under[gi].rays.indices {
            let q = mesh.netTurned(fromPaper: under[gi].sp[i], under[gi].tp[i])
            // Across its line the place stays the paper's: that is what is read.
            if under[gi].alongS == acrossS { if acrossS { under[gi].sp[i] = q.sp } else { under[gi].tp[i] = q.tp } }
        } }
        let fam = cuspFamily(mesh: plain, bounds: bounds, guides: under, acrossS: acrossS, options: o)
        guard fam.sides.count >= 2 else { continue }
        let mid = 0.5 * (fam.tLo + fam.tHi)
        var opt = o
        opt.evenHeight = max(o.evenHeight, 1.0)
        let lines = idx.map { j -> (at: Double, tilt: Double) in
            let c = mesh.creases[j]
            return acrossS ? (c.sp + (mid - c.tp) * c.alongS / c.alongT, c.alongS / c.alongT) : (c.tp + (mid - c.sp) * c.alongT / c.alongS, c.alongT / c.alongS)
        }
        let near = lines.map { $0.at }
        let lo = max(fam.lo, (near.min() ?? fam.lo) - 2.2 * o.window), hi = min(fam.hi, (near.max() ?? fam.hi) + 2.2 * o.window)
        // (fitKinks places a fixed line at its own middle of the things read, which is the page's.)
        let fits = fitKinks(samples: fam.samples, near: near, lo: lo, hi: hi, fixed: lines.map { Optional($0) },
                            shape: idx.map { j in let c = mesh.creases[j]; return Optional(acrossS ? (c.reachOther, c.reach, c.power) : (c.reach, c.reachOther, c.power)) }, options: opt)
        for (n, j) in idx.enumerated() {
            guard let f = fits[n], f.heightSigma > 0, abs(f.height) >= 0.5 * o.cuspZ * f.heightSigma, abs(f.height) >= 0.0004 else { continue }
            let c = mesh.creases[j]
            // No more than half again, and never through nothing to the other way up.
            var more = max(-0.5 * abs(c.height), min(0.5 * abs(c.height), f.height))
            if (c.height + more) * c.height <= 0 { more = -0.5 * c.height }
            let most = o.kinkShapePrior ? min(o.mostHeight, o.mostKinkHeight) : o.mostHeight
            mesh.creases[j].height = max(-most, min(most, c.height + more))
            log.append(String(format: "creases: at a second look the straight things show %.1f mm %@ at the cusp %.0f mm along: it now stands %.1f mm, and holds %.1f mm more paper than the net",
                              abs(more) * 1000, more * c.height > 0 ? "more" : "less", (near[n] - fam.lo) * 1000,
                              abs(mesh.creases[j].height) * 1000, mesh.creases[j].extra(v: 0) * 1000))
        }
    }
    return log
}

/// The page's outline in the paper's own coordinates, from its outline on the net.
func paperPage(_ page: FlatPage, mesh: SheetMesh) -> FlatPage {
    guard !mesh.creases.isEmpty else { return page }
    var out = page
    let turned = page.corners.map { p -> Vec2 in
        let q = mesh.turned(p.x, p.y)
        let r = mesh.paperTurned(fromNet: q.sp, q.tp)
        return Vec2(r.sp, r.tp)
    }
    out.corners = turned.map { let q = mesh.unturned($0.x, $0.y); return Vec2(q.s, q.t) }
    var box = FlatBounds(sMin: .infinity, sMax: -.infinity, tMin: .infinity, tMax: -.infinity)
    for p in turned {
        box.sMin = min(box.sMin, p.x); box.sMax = max(box.sMax, p.x)
        box.tMin = min(box.tMin, p.y); box.tMax = max(box.tMax, p.y)
    }
    out.bounds = box
    var alongS: [Double] = [], alongT: [Double] = []
    for i in 0..<4 {
        let a = turned[i], c = turned[(i + 1) % 4]
        let len = ((c.x - a.x) * (c.x - a.x) + (c.y - a.y) * (c.y - a.y)).squareRoot()
        if abs(c.y - a.y) > abs(c.x - a.x) { alongT.append(len) } else { alongS.append(len) }
    }
    if alongS.count == 2, alongT.count == 2 {
        out.lengthAlongS = (alongS[0] + alongS[1]) / 2
        out.lengthAlongT = (alongT[0] + alongT[1]) / 2
    }
    return out
}
