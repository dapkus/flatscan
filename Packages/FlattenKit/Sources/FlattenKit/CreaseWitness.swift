import Foundation

// A crease placed by witnesses, and its shape fitted as a crease with bent flanks.
//
// A fold is a line where the paper has taken a set, with the paper either side of it
// bent like a sprung beam: steepest at the crease, easing to the panel's own slope over
// a centimetre or a few. The depth sensor smooths that shape away: it reads a ridge too
// low and a valley too shallow, by millimetres, and the net settled on depth spans the
// crease by its chord. Paper measured along the chord is short, and what stands off the
// net is drawn in the wrong place, which shows as a step at the fold.
//
// Depth cannot say where the crease is to better than a centimetre. Other things can,
// and none of them is always there, so each is asked and they are weighed together:
//
//   kink     Straight things that cross the crease (the paper's own sides, lines of print,
//            rules) are bent where the paper stands off the net: by the height times the
//            slant of the sight line (see `liftPrintRelief`). This is geometry, not light:
//            it works under any lamp, and the paper's sides need no print at all. It is
//            also the one witness that names the height.
//   shade    The two panels face the light at different angles, so bare paper changes
//            brightness across the line. Gone under a lamp straight overhead or many lamps.
//   line     The crease's own mark in the photo: fibre whitened or scuffed, or a thin
//            shadow, a fraction of a millimetre wide, straight, right across the page.
//   depth    The turn in the depth profile, fitted through the sensor's blur. Coarse, but
//            always there: it sets where the others look, and stands when they are silent.
//   parallax Where the capture has two placed photos and their relief was worked out
//            (ParallaxRelief.swift), the relief's own ridge.
//
// With the place settled, only the height and the reach of the flanks are solved, from
// the kinks. When no witness speaks with confidence, or the kinks show nothing gained by
// a crease, nothing is changed at all.

public struct CreaseWitnessOptions {
    // MARK: Switches: an on/off for a rule (12)
    /// Place the creases by witnesses and fit each as a crease with bent flanks.
    public var enabled = false
    /// After a crease was fitted, the paper's sides are still asked for what is left
    /// (the older, shapeless reading of them).
    public var thenSides = false
    /// The creases are kept as cusps laid over the net (CreaseLayer.swift): found from the
    /// kinks of the straight things anywhere on the sheet, not only where depth has a
    /// crease, and each a free line. False: the earlier way, in which the net is raised.
    public var layer = true
    public var tiltFine = false
    /// With the layer on, compare the capture's photos for the cusps' heights even when
    /// parallax relief itself is off.
    public var heightsFromPhotos = true
    /// Lay a cusp whose height the kinks alone gave (the fixed shape `kinkShapePrior`),
    /// where the photos cannot measure it. Off: a cusp is laid only when the capture's
    /// photos measured its height (CuspHeight.swift); the kinks still place creases for
    /// the photos to measure. On real sheets the kinks' heights drew pages up to 13 mm
    /// too long and bent print on zigzag mail, while measured heights closed folds; for
    /// experiments.
    public var kinkCusps = false
    /// Look for cusps in the photos' heights alone, where no straight thing is kinked
    /// (`findCuspsByParallax`). Off: one witness alone is not believed, and a crease must
    /// be placed by the kinks and measured by the photos. On a zigzag letter the photos
    /// alone read a bulge 80 mm wide as a cusp, and its text lines bent 0.09 to 0.17 mm;
    /// for experiments.
    public var photoOnlyCusps = false
    /// Keep the paper, on average, at the net's own distance (see `measureCreases`).
    public var keepMean = true
    /// Cusps are kept only if the lines of print are then no less straight than on the
    /// sheet fitted without them, by more than this share and this much, mm (see `fitSheetMesh`).
    public var printJudges = true
    /// The shape of a cusp the kinks alone gave (no photos to measure it): straight
    /// flanks, reaching `reachPerHeight` times its height, between `reachLeast` and
    /// `reachMost`; and no taller than `mostKinkHeight`. This is how real folds measured
    /// between photos lie on the net (thirds, half folds and letters from envelopes, of
    /// any printed sheet: the net cuts across a fold much as a tent's base does, 4 to 6
    /// times as wide each side as the fold stands off it, and none stood more than
    /// 10 mm): a prior about paper and the depth sensor, not about any page's content.
    public var kinkShapePrior = true
    /// The two flanks of a crease may reach different distances (the paper one side of
    /// a fold often lies flatter than the other).
    public var unevenFlanks = false
    /// Also try flanks that die away from the crease by the same share for each step
    /// (shape 0), as paper sprung at a set crease lies: most of its slope, and of the
    /// paper it holds beyond the net's, is then within a centimetre of the crease.
    public var decayFlanks = false
    // MARK: Sensor facts: measured once (3)
    /// A traced point of a paper's side, and of a line of print, is this uncertain, meters.
    public var sideSigma = 0.0004
    public var printSigma = 0.00015
    /// The depth sensor's blur across the page, meters (one sigma of a Gaussian).
    public var depthBlur = SensorFacts.depthBlur
    // MARK: Weights: limits and terms of a score or an energy (36)
    /// How far from where depth put a crease the witnesses look, meters.
    public var band = 0.025
    /// Straight things are read this far either side of the crease, meters.
    public var window = 0.055
    /// A crease that stands off the net by less than this is left alone, meters.
    public var minHeight = 0.0012
    /// No crease is believed to stand off the net by more, meters.
    public var mostHeight = 0.012
    /// The share of the straight things' bend near the crease that the crease's shape
    /// must explain before it is believed.
    public var kinkGain = 0.45
    /// Sight lines that slant less than this across the line say nothing of height.
    public var minLever = 0.05
    /// A change of brightness across the line smaller than this share is not a witness.
    public var shadeStep = 0.012
    /// How many times its own noise a photo witness must stand out to speak.
    public var shadeZ = 6.0
    public var lineZ = 7.0
    /// A thin line stronger than this share of the paper's brightness is ink, not a crease.
    public var lineInk = 0.15
    /// Witnesses further apart than this do not agree, meters.
    public var agree = 0.004
    /// One witness alone is believed only this near to where depth put the crease, meters.
    public var lone = 0.010
    /// Depth must show the sheet turning by at least this at a crease, degrees: less is
    /// no fold, and no witness is asked.
    public var minTurnDeg = 4.0
    /// Where the place moved by more than this from depth's, the net bends freely at
    /// the new place instead, meters.
    public var moveCrease = 0.003
    /// A crease's slant from square to the paper's sides is looked for up to this
    /// (ds/dt), in steps of `tiltStep`, then finer.
    public var tiltMost = 0.12
    /// How firmly the height is held even along a crease: a crease in a sheet folded
    /// flat and opened keeps much the same set from end to end. 0: free; 1: the
    /// difference between the ends costs as much as the height itself.
    public var evenHeight = 0.05
    /// A cusp is believed only when it stands this many times its own uncertainty, and
    /// each of the paper's two sides alone shows it, the same way up, at least this
    /// share of the height.
    public var cuspZ = 6.0
    public var cuspEachSide = 0.3
    /// The least height of a cusp that is laid over the net, meters.
    public var cuspMinHeight = 0.0015
    /// Where the capture's photos name heights (CuspHeight.swift), a cusp is measured
    /// from them when each flank has at least this many patches of print in its reach;
    /// it is kept when it stands this many times its uncertainty, and this high, meters.
    public var cuspPatches = 6
    public var printSlack = 0.25
    public var printSlackMM = 0.03
    /// No strip of the picture is drawn more than this share wider across a crease than
    /// the net alone would draw it (see `measureCreases`): a cusp never opens a gap.
    public var mostStretch = 0.5
    /// The share taken of what the net's own bend under a cusp adds to its paper (see `measureCreases`).
    public var netTurn = 1.0
    /// A crease more than this from square to the paper's sides (ds/dt) is believed
    /// only on agreeing evidence: print kinked with the sides, and the two sides, each
    /// alone, within `skewSides` of each other in height. Otherwise it is fitted again
    /// held to this slant.
    public var squareTilt = 0.035
    public var skewSides = 0.6
    /// A cusp must explain this much more of the straight things' bend than an even
    /// bow of each would: paper that curls bends them too, with no crease in it.
    public var overBow = 0.10
    public var reachPerHeight = 5.0
    public var reachLeast = 0.012
    public var reachMost = 0.04
    public var mostKinkHeight = 0.010
    /// A cusp that only the photos show (no straight thing is kinked at it) must stand
    /// this many times its uncertainty and explain this share of the patches' scatter.
    public var cuspPhotoZ = 10.0
    public var cuspPhotoGain = 0.3
    /// And have this many patches of print within each flank's reach.
    public var cuspPhotoPatches = 30
    public var cuspParallaxZ = 4.0
    public var cuspParallaxLeast = 0.0007
    // MARK: Method: a step size, a count or a grid of the arithmetic (3)
    /// The reaches tried for the flanks, meters: how far from the crease the paper is bent.
    public var reaches: [Double] = [0.008, 0.012, 0.018, 0.027, 0.04, 0.055]
    public var tiltStep = 0.03
    /// How far apart places are tried when the sheet is searched for cusps, meters.
    public var cuspEvery = 0.03
    // MARK: To remove or justify (1)
    /// Say in the log what was looked at and why it was not believed; for experiments.
    public var explain = false
    public init() {}
}

/// What one witness said of one crease.
public struct CreaseVote: Codable, Equatable {
    /// "kink", "shade", "line", "depth" or "parallax".
    public var witness: String
    /// Where across the flat sheet, mm from depth's own place for the crease.
    public var offsetMM: Double
    /// One sigma, mm.
    public var sigmaMM: Double
    /// How strongly it spoke: the share of bend explained (kink), the step in brightness
    /// (shade), or how many times its noise it stood out.
    public var strength: Double
}

/// One crease: who spoke, what was settled, what was done.
public struct CreaseWitnessReport: Codable, Equatable {
    /// 1-based, across the page.
    public var index: Int
    /// Where depth put it, mm across the flat sheet from the page's low side.
    public var depthAtMM: Double
    /// Where it was settled, mm, the same way.
    public var atMM: Double
    public var votes: [CreaseVote]
    /// The witnesses the place was taken from.
    public var placedBy: [String]
    /// The widest gap between those that spoke with confidence, mm. Nil with fewer than two.
    public var spreadMM: Double? = nil
    /// The height fitted at the crease (toward the camera positive), mm, at the page's
    /// low and high side along the crease; and the flanks' reach, mm. Nil: none fitted.
    public var heightMM: [Double]? = nil
    public var reachMM: Double? = nil
    /// True when the net was changed for this crease.
    public var applied = false
}

// MARK: - The shape

/// The crease's shape: 1 at the crease, falling to 0 at `reach` either side, steepest
/// at the crease. `power` 1 is a tent with straight flanks; 2 flanks bent evenly, as a
/// strip sprung by a turn at its end; 3 flanks bent most near the crease.
let creaseDecay = 4.0
let creaseDecayEnd = Maths.exp(-4.0)

@inline(__always)
func creaseShape(_ d: Double, reach: Double, power: Int) -> Double {
    let u = 1 - abs(d) / reach
    guard u > 0 else { return 0 }
    switch power {
    case 0:
        // Dying away as a sprung strip does under its own weight: by the same share for
        // each step from the crease (to a fiftieth at `reach`, where it is cut off).
        return (Maths.exp(-creaseDecay * (1 - u)) - creaseDecayEnd) / (1 - creaseDecayEnd)
    case 1: return u
    case 2: return u * u
    default: return u * u * u
    }
}

// MARK: - Kinks

/// One traced point of a straight thing that crosses the creases.
struct KinkSample {
    /// Across the creases and along them, on the flat sheet (the model's s and t), meters.
    var s: Double
    var t: Double
    /// Where the point sits across its line, meters (any origin: each line has its own).
    var off: Double
    /// Paper standing e off the net here moves the point by −lever · e across its line.
    var lever: Double
    var sigma: Double
    /// Which straight thing it belongs to.
    var guide: Int
}

struct KinkFit {
    /// The crease's place (s at `tMid`) and its slant (ds/dt).
    var at: Double
    var tilt: Double
    var reach: Double
    /// The reach on the side of larger s, when it is not the same.
    var reachHi: Double? = nil
    var power: Int
    /// Height at the crease: `height + slope · (t − tMid) / tHalf`, meters.
    var height: Double
    var slope: Double
    var tMid: Double
    var tHalf: Double
    /// Share of the bend (weighted squares off the lines' own straight) explained.
    var gain: Double
    /// One sigma of the place, meters.
    var sigma: Double
    var points: Int
    var guides: Int
    /// One sigma of the height, meters.
    var heightSigma = 0.0
    /// The height each straight thing alone gives (its index among the guides), meters.
    var each: [(guide: Int, height: Double)] = []
    /// The share of the bend an even bow of each straight thing, with no crease, explains.
    var bowGain = 0.0

    func heightAt(t: Double) -> Double { height + slope * (t - tMid) / tHalf }
    func lift(s: Double, t: Double) -> Double {
        let d = s - at - tilt * (t - tMid)
        return heightAt(t: t) * creaseShape(d, reach: d > 0 ? reachHi ?? reach : reach, power: power)
    }
}

/// Fits creases with bent flanks to the bend of the straight things that cross them,
/// all the creases at once: each straight thing keeps one straight line of its own from
/// end to end of the sheet (`lo`…`hi`), and what it is off that line by is laid to the
/// creases' shapes. `near` is where depth put each crease. With `fixed[j]` set, that
/// crease's place and slant are those given and only its height and reach are solved.
/// One result for each crease; nil where the things in reach say nothing.
func fitKinks(samples all: [KinkSample], near: [Double], lo: Double, hi: Double,
              fixed: [(at: Double, tilt: Double)?] = [], shape fixedShape: [(reach: Double, reachHi: Double?, power: Int)?] = [],
              options o: CreaseWitnessOptions) -> [KinkFit?] {
    let J = near.count
    var none = [KinkFit?](repeating: nil, count: J)
    guard J >= 1, let first = near.min(), let last = near.max() else { return none }
    // The lines that run well past every crease.
    var byGuide: [Int: [KinkSample]] = [:]
    for q in all where q.s >= lo && q.s <= hi && abs(q.lever) >= o.minLever { byGuide[q.guide, default: []].append(q) }
    var pts: [KinkSample] = []
    var groups: [(lo: Int, hi: Int)] = []
    var tLo = Double.infinity, tHi = -Double.infinity
    for (_, g) in byGuide.sorted(by: { $0.key < $1.key }) {
        // Each must run well past the creases on both sides.
        let cover = J == 1 ? 0.65 * min(first - lo, hi - last) : 0.02
        guard g.count >= 12, let a = g.map({ $0.s }).min(), let b = g.map({ $0.s }).max(),
              first - a >= cover, b - last >= cover else { continue }
        groups.append((pts.count, pts.count + g.count))
        pts += g
        for q in g { tLo = min(tLo, q.t); tHi = max(tHi, q.t) }
    }
    // The lines must stand apart along the crease: one line, or several side by side,
    // cannot tell a crease from a nick or a curl at one edge.
    guard groups.count >= 2, pts.count >= 24, tHi - tLo >= 0.04 else { return none }
    let tMid = 0.5 * (tLo + tHi), tHalf = max(0.5 * (tHi - tLo), 1e-6)
    let n = pts.count
    let w = pts.map { 1 / ($0.sigma * $0.sigma) }
    let sMid = 0.5 * (lo + hi)
    let u = pts.map { $0.s - sMid }
    let tau = pts.map { ($0.t - tMid) / tHalf }

    /// Takes each line's own straight (a level and a slope) out of `v`.
    func straighten(_ v: inout [Double]) {
        for g in groups {
            var s0 = 0.0, s1 = 0.0, s2 = 0.0, b0 = 0.0, b1 = 0.0
            for i in g.lo..<g.hi { s0 += w[i]; s1 += w[i] * u[i]; s2 += w[i] * u[i] * u[i]; b0 += w[i] * v[i]; b1 += w[i] * u[i] * v[i] }
            let det = s0 * s2 - s1 * s1
            guard det > 1e-18 * s0 * s2 else { continue }
            let a = (b0 * s2 - b1 * s1) / det, b = (b1 * s0 - b0 * s1) / det
            for i in g.lo..<g.hi { v[i] -= a + b * u[i] }
        }
    }
    var r = pts.map { $0.off }
    straighten(&r)
    var sse0 = 0.0
    for i in 0..<n { sse0 += w[i] * r[i] * r[i] }
    guard sse0 > 0 else { return none }

    struct Shape { var at: Double; var tilt: Double; var reach: Double; var power: Int; var reachHi: Double? = nil }
    // Each crease's two columns (its height, and the change of height along it).
    var cols = [[Double]](repeating: [Double](repeating: 0, count: n), count: 2 * J)
    func build(_ j: Int, _ sh: Shape) -> Bool {
        var any = 0
        for i in 0..<n {
            let d = pts[i].s - sh.at - sh.tilt * (pts[i].t - tMid)
            let k = -pts[i].lever * creaseShape(d, reach: d > 0 ? sh.reachHi ?? sh.reach : sh.reach, power: sh.power)
            cols[2 * j][i] = k; cols[2 * j + 1][i] = k * tau[i]
            if k != 0 { any += 1 }
        }
        guard any >= 8 else { return false }
        straighten(&cols[2 * j]); straighten(&cols[2 * j + 1])
        return true
    }
    // Normal equations over the columns in `use`; rebuilt for crease `j` only when it changes.
    var gram = [Double](repeating: 0, count: 4 * J * J), rhs = [Double](repeating: 0, count: 2 * J)
    func refresh(_ j: Int) {
        for a in [2 * j, 2 * j + 1] {
            var b = 0.0
            for i in 0..<n { b += w[i] * cols[a][i] * r[i] }
            rhs[a] = b
            for c in 0..<(2 * J) {
                var s = 0.0
                for i in 0..<n { s += w[i] * cols[a][i] * cols[c][i] }
                gram[a * 2 * J + c] = s; gram[c * 2 * J + a] = s
            }
        }
    }
    func solve(without skip: Int? = nil) -> (sse: Double, theta: [Double])? {
        let use = (0..<(2 * J)).filter { $0 / 2 != skip }
        let m = use.count
        guard m > 0 else { return (sse0, []) }
        var a = [Double](repeating: 0, count: m * m), b = [Double](repeating: 0, count: m)
        for (p, cp) in use.enumerated() {
            b[p] = rhs[cp]
            for (q, cq) in use.enumerated() { a[p * m + q] = gram[cp * 2 * J + cq] }
            // The change of height along a crease is held gently to none; a whisker
            // keeps a crease with nothing in reach from making the system singular.
            if cp % 2 == 1 { a[p * m + p] += o.evenHeight * gram[(cp - 1) * 2 * J + cp - 1] }
            a[p * m + p] += 1e-9 * sse0 + 1e-30
        }
        guard let th = solveLinearSystem(a, b, n: m) else { return nil }
        // sse = sse0 − 2 θ·b + θᵀGθ, with the plain gram (no ridge).
        var fit = 0.0, quad = 0.0
        for (p, cp) in use.enumerated() {
            fit += th[p] * rhs[cp]
            for (q, cq) in use.enumerated() { quad += th[p] * gram[cp * 2 * J + cq] * th[q] }
        }
        var theta = [Double](repeating: 0, count: 2 * J)
        for (p, cp) in use.enumerated() { theta[cp] = th[p] }
        return (max(0, sse0 - 2 * fit + quad), theta)
    }

    var shapes: [Shape] = []
    for j in 0..<J {
        let f = j < fixed.count ? fixed[j] : nil
        shapes.append(Shape(at: f?.at ?? near[j], tilt: f?.tilt ?? 0, reach: 0.027, power: 1))
        _ = build(j, shapes[j]); refresh(j)
    }
    var perPlace = [[(at: Double, sse: Double)]](repeating: [], count: J)
    for sweep in 0..<2 {
        for j in 0..<J {
            let f = j < fixed.count ? fixed[j] : nil
            // No further than the next crease, or the sheet's end.
            var room = min(near[j] - lo, hi - near[j])
            for k in 0..<J where k != j { room = min(room, abs(near[k] - near[j]) * 0.9) }
            // The flanks must end well inside what is read, or they cannot be told from
            // the lines' own straight.
            var reaches = o.reaches.filter { $0 <= room / (o.decayFlanks ? 1.25 : 1.6) }
            let given = j < fixedShape.count ? fixedShape[j] : nil
            if let g = given { reaches = [g.reach]; shapes[j].reachHi = g.reachHi }
            guard !reaches.isEmpty else { continue }
            func search(places: [Double], tilts: [Double], powers: [Int], record: Bool) {
                var best = shapes[j]
                var bestSse = Double.infinity
                if build(j, best) { refresh(j); bestSse = solve()?.sse ?? .infinity }
                for at in places {
                    var here = Double.infinity
                    for tilt in tilts { for reach in reaches { for power in powers {
                        let sh = Shape(at: at, tilt: tilt, reach: reach, power: power, reachHi: given?.reachHi)
                        guard build(j, sh) else { continue }
                        refresh(j)
                        guard let s = solve() else { continue }
                        here = min(here, s.sse)
                        if s.sse < bestSse { bestSse = s.sse; best = sh }
                    } } }
                    if record, here.isFinite { perPlace[j].append((at, here)) }
                }
                shapes[j] = best
                _ = build(j, best); refresh(j)
            }
            if let f = f {
                search(places: [f.at], tilts: [f.tilt], powers: given.map { [$0.power] } ?? [1, 2, 3], record: false)
            } else {
                let steps = Int((o.band / 0.001).rounded(.down))
                if sweep == 1 { perPlace[j] = [] }
                let tiltSteps = max(0, Int((o.tiltMost / o.tiltStep).rounded()))
                search(places: (-steps...steps).map { near[j] + Double($0) * 0.001 }, tilts: (-tiltSteps...tiltSteps).map { Double($0) * o.tiltStep }, powers: o.decayFlanks ? [0, 1, 2] : [1, 2], record: true)
                let at = shapes[j].at, tilt = shapes[j].tilt
                search(places: (-4...4).map { at + Double($0) * 0.00025 }, tilts: [max(-o.tiltMost, tilt - o.tiltStep / 2), tilt, min(o.tiltMost, tilt + o.tiltStep / 2)], powers: o.decayFlanks ? [0, 1, 2, 3] : [1, 2, 3], record: false)
                if o.unevenFlanks {
                    // Each flank its own reach, with the place tried again about where it was.
                    var best = shapes[j]
                    var bestSse = solve()?.sse ?? .infinity
                    for step in -3...3 { for lo in reaches { for hi in reaches where hi != lo {
                        let sh = Shape(at: shapes[j].at + Double(step) * 0.001, tilt: shapes[j].tilt, reach: lo, power: shapes[j].power, reachHi: hi)
                        guard build(j, sh) else { continue }
                        refresh(j)
                        if let s = solve(), s.sse < bestSse { bestSse = s.sse; best = sh }
                    } } }
                    shapes[j] = best
                    _ = build(j, best); refresh(j)
                }
                if o.tiltFine {
                    let at = shapes[j].at, tilt = shapes[j].tilt, cur = shapes[j]
                    var best = cur
                    var bestSse = solve()?.sse ?? .infinity
                    for da in -3...3 { for dt in -2...2 {
                        var sh = cur
                        sh.at = at + Double(da) * 0.00025; sh.tilt = max(-o.tiltMost, min(o.tiltMost, tilt + Double(dt) * o.tiltStep / 6))
                        guard build(j, sh) else { continue }
                        refresh(j)
                        if let s = solve(), s.sse < bestSse { bestSse = s.sse; best = sh }
                    } }
                    shapes[j] = best
                    _ = build(j, best); refresh(j)
                }
            }
        }
    }
    guard let full = solve() else { return none }
    // What an even bow of each line would explain, for comparison.
    var bowSse = sse0
    do {
        var q = u.map { $0 * $0 }
        straighten(&q)
        for g in groups {
            var qr = 0.0, qq = 0.0
            for i in g.lo..<g.hi { qr += w[i] * q[i] * r[i]; qq += w[i] * q[i] * q[i] }
            if qq > 0 { bowSse -= qr * qr / qq }
        }
    }
    let dof = Double(max(1, n - 2 * groups.count - 4 * J))
    for j in 0..<J {
        guard let less = solve(without: j), less.sse > 0 else { continue }
        var sigma = 0.0005
        if !(j < fixed.count && fixed[j] != nil) {
            let limit = full.sse * (1 + 4 / dof)
            var far = 0.0
            let least = perPlace[j].map { $0.sse }.min() ?? full.sse
            for q in perPlace[j] where q.sse - least <= limit - full.sse { far = max(far, abs(q.at - shapes[j].at)) }
            sigma = max(0.0005, far / 2)
        }
        var mine = 0
        for i in 0..<n where abs(pts[i].s - shapes[j].at) <= shapes[j].reach { mine += 1 }
        var fit = KinkFit(at: shapes[j].at, tilt: shapes[j].tilt, reach: shapes[j].reach, power: shapes[j].power,
                          height: full.theta[2 * j], slope: full.theta[2 * j + 1], tMid: tMid, tHalf: tHalf,
                          gain: 1 - full.sse / less.sse, sigma: sigma, points: mine, guides: groups.count)
        fit.reachHi = shapes[j].reachHi
        fit.bowGain = 1 - max(0, bowSse) / sse0
        // How sure the height is: the scatter left, through the column's own weight
        // (the lines' points are not independent: a traced side wanders over a centimetre
        // or so, so the count is taken a fifth of what it is).
        let own = gram[2 * j * 2 * J + 2 * j]
        if own > 0 { fit.heightSigma = (full.sse / max(1, dof / 5) / own).squareRoot() }
        for g in groups {
            var num = 0.0, den = 0.0
            for i in g.lo..<g.hi {
                var left = r[i]
                for c in 0..<(2 * J) where c / 2 != j { left -= full.theta[c] * cols[c][i] }
                num += w[i] * cols[2 * j][i] * left; den += w[i] * cols[2 * j][i] * cols[2 * j][i]
            }
            if den > 0 { fit.each.append((pts[g.lo].guide, num / den)) }
        }
        none[j] = fit
    }
    return none
}

// MARK: - The photo across a crease

/// The photo's brightness on the flat sheet in a band across one crease: columns run
/// across the crease (s), rows along it (t).
struct CreaseStrip {
    /// s of column 0 and t of row 0, meters, and the steps.
    var s0: Double
    var ds: Double
    var t0: Double
    var dt: Double
    var nx: Int
    var ny: Int
    /// Brightness 0…255, row by row; negative where the photo shows nothing.
    var lum: [Float]

    func s(_ x: Double) -> Double { s0 + x * ds }
}

struct PhotoVote {
    var at: Double
    var sigma: Double
    var strength: Double
}

private func medianOf(_ v: [Double]) -> Double {
    guard !v.isEmpty else { return 0 }
    let s = v.sorted()
    return s[s.count / 2]
}

private func madSigmaOf(_ v: [Double], about m: Double) -> Double {
    1.4826 * medianOf(v.map { abs($0 - m) })
}

/// The change in the bare paper's brightness across the line, if there is one. `tilt`
/// is the line's slant (ds/dt); the place is where it crosses the strip's middle row.
func shadeWitness(_ strip: CreaseStrip, options o: CreaseWitnessOptions) -> (vote: PhotoVote, tilt: Double)? {
    let nx = strip.nx, ny = strip.ny
    let bands = 6, rowsPer = ny / bands
    guard nx >= 40, rowsPer >= 4 else { return nil }
    // Bare paper in each column of each band of rows: the brightness three quarters of
    // its rows are under.
    var paper = [[Double]](repeating: [Double](repeating: .nan, count: nx), count: bands)
    var col: [Float] = []
    for b in 0..<bands {
        for x in 0..<nx {
            col.removeAll(keepingCapacity: true)
            for y in (b * rowsPer)..<((b + 1) * rowsPer) { let v = strip.lum[y * nx + x]; if v >= 0 { col.append(v) } }
            guard col.count >= max(3, rowsPer / 2) else { continue }
            col.sort()
            paper[b][x] = Maths.log(max(8, Double(col[col.count * 3 / 4])))
        }
    }
    let near = max(1, Int((0.001 / strip.ds).rounded())), far = max(near + 2, Int((0.007 / strip.ds).rounded()))
    guard nx > 2 * far + 10 else { return nil }
    let tMidRow = Double(ny) / 2
    var best: (vote: PhotoVote, tilt: Double)?
    for tiltStep in -8...8 {
        let tilt = Double(tiltStep) * 0.0125
        // The bands laid over one another along the slant.
        var prefix = [Double](repeating: 0, count: nx + 1), count = [Int](repeating: 0, count: nx + 1)
        for x in 0..<nx {
            var sum = 0.0, cnt = 0
            for b in 0..<bands {
                let tRow = (Double(b) + 0.5) * Double(rowsPer) - tMidRow
                let xs = x + Int((tilt * tRow * strip.dt / strip.ds).rounded())
                guard xs >= 0, xs < nx, !paper[b][xs].isNaN else { continue }
                sum += paper[b][xs]; cnt += 1
            }
            let ok = cnt >= bands - 1
            prefix[x + 1] = prefix[x] + (ok ? sum / Double(cnt) : 0); count[x + 1] = count[x] + (ok ? 1 : 0)
        }
        func mean(_ a: Int, _ b: Int) -> Double? { count[b] - count[a] >= (b - a) * 3 / 4 ? (prefix[b] - prefix[a]) / Double(count[b] - count[a]) : nil }
        var step = [Double](repeating: .nan, count: nx)
        var seen: [Double] = []
        for x in far..<(nx - far) {
            guard let l = mean(x - far, x - near), let r = mean(x + near + 1, x + far + 1) else { continue }
            step[x] = r - l; seen.append(step[x])
        }
        guard seen.count >= 20 else { continue }
        // A slow change of light across the band is not a step.
        let base = medianOf(seen)
        let noise = max(0.002, madSigmaOf(seen, about: base))
        var top = -1
        for x in far..<(nx - far) where !step[x].isNaN {
            if top < 0 || abs(step[x] - base) > abs(step[top] - base) { top = x }
        }
        guard top >= 0 else { continue }
        let size = abs(step[top] - base)
        guard size >= o.shadeStep, size >= o.shadeZ * noise else { continue }
        // A step holds its height over the width of the windows; a dark column (a rule, a
        // column of print) rises and falls again within them.
        let sign = step[top] - base > 0 ? 1.0 : -1.0
        var held = 0, asked = 0
        let x0 = max(far, top - far + near), x1 = min(nx - far - 1, top + far - near)
        guard x0 <= x1 else { continue }
        for x in x0...x1 where !step[x].isNaN {
            asked += 1
            if sign * (step[x] - base) > 0 { held += 1 }
        }
        guard asked > 0, held * 10 >= asked * 9 else { continue }
        // The step itself: where the paper's brightness changes fastest near there. The
        // slant that makes it sharpest is the line's.
        let h = max(1, Int((0.0006 / strip.ds).rounded()))
        var at = Double(top), steepest = 0.0
        let y0 = max(h, top - far / 2), y1 = min(nx - h - 1, top + far / 2)
        guard y0 <= y1 else { continue }
        for x in y0...y1 {
            guard let l = mean(x - h, x), let r = mean(x + 1, x + h + 1) else { continue }
            let g = sign * (r - l)
            if g > steepest { steepest = g; at = Double(x) }
        }
        if best == nil || steepest > best!.vote.sigma {
            // (sigma carries the steepness until the best is chosen)
            best = (PhotoVote(at: strip.s(at), sigma: steepest, strength: size), tilt)
        }
    }
    guard var b = best else { return nil }
    b.vote.sigma = 0.001
    return b
}

/// The crease's own thin line, if the photo shows one. `tilt` is its slant (ds/dt).
func lineWitness(_ strip: CreaseStrip, options o: CreaseWitnessOptions) -> (vote: PhotoVote, tilt: Double)? {
    let nx = strip.nx, ny = strip.ny
    let d = max(1, Int((0.0006 / strip.ds).rounded()))
    guard nx >= 40 + 2 * d, ny >= 24 else { return nil }
    // How much each point is brighter (or darker) than the paper just either side of it,
    // as a share; ink edges, which are far stronger than any crease, are left out.
    let bands = 6
    let rowsPer = ny / bands
    guard rowsPer >= 4 else { return nil }
    // Per band and column: the middle of the shares on bright rows and on dark rows.
    var bright = [[Double]](repeating: [Double](repeating: .nan, count: nx), count: bands), dark = bright
    var all: [Float] = []
    for v in strip.lum where v >= 0 { all.append(v) }
    guard all.count >= nx * ny / 2 else { return nil }
    all.sort()
    let white = Double(all[all.count * 9 / 10])
    var vb: [Double] = [], vd: [Double] = []
    for b in 0..<bands {
        for x in d..<(nx - d) {
            vb.removeAll(keepingCapacity: true); vd.removeAll(keepingCapacity: true)
            for y in (b * rowsPer)..<((b + 1) * rowsPer) {
                let c = Double(strip.lum[y * nx + x]), l = Double(strip.lum[y * nx + x - d]), r = Double(strip.lum[y * nx + x + d])
                guard c >= 0, l >= 0, r >= 0 else { continue }
                let level = max(20, 0.5 * (l + r))
                // The two sides must be alike: across an ink edge they are not.
                guard abs(l - r) <= 0.08 * level else { continue }
                let share = (c - 0.5 * (l + r)) / level
                guard abs(share) <= o.lineInk else { continue }
                if level >= 0.6 * white { vb.append(share) } else { vd.append(share) }
            }
            if vb.count >= max(3, rowsPer / 3) { bright[b][x] = medianOf(vb) }
            if vd.count >= max(3, rowsPer / 3) { dark[b][x] = medianOf(vd) }
        }
    }
    // The line may slant a little from the model's creases: the bands are laid over one
    // another at each slant and the tallest peak is taken.
    let tMidRow = Double(ny) / 2
    var best: (z: Double, x: Int, tilt: Double)?
    for tiltStep in -12...12 {
        let tilt = Double(tiltStep) * 0.008
        for field in [bright, dark] {
            var sum = [Double](repeating: 0, count: nx), cnt = [Int](repeating: 0, count: nx)
            for b in 0..<bands {
                let tRow = (Double(b) + 0.5) * Double(rowsPer) - tMidRow
                let shift = Int((tilt * tRow * strip.dt / strip.ds).rounded())
                for x in 0..<nx {
                    let xs = x + shift
                    guard xs >= 0, xs < nx, !field[b][xs].isNaN else { continue }
                    sum[x] += field[b][xs]; cnt[x] += 1
                }
            }
            var prof: [Double] = [], idx: [Int] = []
            for x in 0..<nx where cnt[x] >= bands - 1 { prof.append(sum[x] / Double(cnt[x])); idx.append(x) }
            guard prof.count >= 30 else { continue }
            let m = medianOf(prof), sd = max(1e-5, madSigmaOf(prof, about: m))
            for (i, x) in idx.enumerated() {
                let z = abs(prof[i] - m) / sd
                if best == nil || z > best!.z { best = (z, x, tilt) }
            }
        }
    }
    guard let b = best, b.z >= o.lineZ else { return nil }
    return (PhotoVote(at: strip.s(Double(b.x)), sigma: 0.0005, strength: b.z), b.tilt)
}

// MARK: - Depth, through the sensor's blur

/// A crease with bent flanks as the depth sensor would read it, fitted to a profile.
struct BlurredCreaseFit {
    /// The crease's place along the profile, meters.
    var at: Double
    /// The turn of slope at the crease (the panels' own), and the height and reach of
    /// the crease's shape standing on that: all of the true paper, before the blur.
    var turn: Double
    var height: Double
    var reach: Double
    var power: Int
    /// Weighted squares left, with this fit and with the panels alone (no shape).
    var sse: Double
    var sseHinge: Double
    /// One sigma of the place, meters.
    var sigma: Double
}

/// The depth profile near a crease as points for `fitBlurredCrease`: for each millimetre bin with
/// three heights or more, its middle, its median height with a turn of `turn` radians put back
/// past `c`, and its count as weight. In order of place: a dictionary's own order changes from
/// run to run, and the fit's sums, and so its choice of place, would change with it.
func depthPoints(bins: [Int: [Double]], near c: Double, window: Double, turn: Double)
    -> (xs: [Double], hs: [Double], ws: [Double]) {
    var xs: [Double] = [], hs: [Double] = [], ws: [Double] = []
    for b in bins.keys.sorted() where abs((Double(b) + 0.5) * 0.001 - c) <= window + 0.001 {
        guard let v = bins[b], v.count >= 3 else { continue }
        let sorted = v.sorted()
        let x = (Double(b) + 0.5) * 0.001
        xs.append(x); hs.append(sorted[sorted.count / 2] + Maths.tan(turn) * max(0, x - c)); ws.append(Double(v.count))
    }
    return (xs, hs, ws)
}

/// Fits `h ≈ blur ∗ (level + slope·x + turn·(x − at)₊ + height·shape((x − at)/reach))`
/// to a depth profile (`xs` ascending or not, `hs` heights, `ws` weights) by trying
/// places within `band` of `near` and each reach; the rest is linear. With `fixedAt` the
/// place is that. `shape: false` fits the panels' turn alone.
func fitBlurredCrease(xs: [Double], hs: [Double], ws: [Double], near: Double, band: Double, window: Double,
                      blur: Double, fixedAt: Double? = nil, shape: Bool = true,
                      options o: CreaseWitnessOptions) -> BlurredCreaseFit? {
    var idx: [Int] = []
    for i in xs.indices where abs(xs[i] - near) <= window && ws[i] > 0 { idx.append(i) }
    guard idx.count >= 12 else { return nil }
    let n = idx.count
    let x = idx.map { xs[$0] - near }, h = idx.map { hs[$0] }, w = idx.map { ws[$0] }
    // The blur, as weights at offsets.
    let taps = 16
    var off: [Double] = [], gw: [Double] = []
    var total = 0.0
    for k in -taps...taps {
        let e = Double(k) / Double(taps) * 3 * blur
        let g = blur > 0 ? Maths.exp(-0.5 * (e / blur) * (e / blur)) : (k == 0 ? 1 : 0)
        off.append(blur > 0 ? e : 0); gw.append(g); total += g
    }
    for k in gw.indices { gw[k] /= total }
    func blurred(_ f: (Double) -> Double, _ at: Double) -> Double {
        var s = 0.0
        for k in gw.indices where gw[k] > 0 { s += gw[k] * f(at + off[k]) }
        return s
    }
    func solve(at: Double, reach: Double, power: Int, withShape: Bool) -> (sse: Double, theta: [Double])? {
        let m = withShape ? 4 : 3
        var a = [Double](repeating: 0, count: m * m), b = [Double](repeating: 0, count: m)
        var rows = [[Double]](repeating: [Double](repeating: 0, count: m), count: n)
        for i in 0..<n {
            let d = x[i] - at
            rows[i][0] = 1; rows[i][1] = x[i]
            rows[i][2] = blurred({ max(0, $0) }, d)
            if withShape { rows[i][3] = blurred({ creaseShape($0, reach: reach, power: power) }, d) }
            for p in 0..<m { b[p] += w[i] * rows[i][p] * h[i]; for q in 0..<m { a[p * m + q] += w[i] * rows[i][p] * rows[i][q] } }
        }
        guard let th = solveLinearSystem(a, b, n: m) else { return nil }
        var sse = 0.0
        for i in 0..<n { var e = h[i]; for p in 0..<m { e -= th[p] * rows[i][p] }; sse += w[i] * e * e }
        return (sse, th)
    }
    let places: [Double]
    if let f = fixedAt { places = [f - near] } else {
        let steps = Int((band / 0.001).rounded(.down))
        places = (-steps...steps).map { Double($0) * 0.001 }
    }
    let reaches = o.reaches.filter { $0 <= window / 1.25 }
    var best: (sse: Double, th: [Double], at: Double, reach: Double, power: Int)?
    var hinge: (sse: Double, th: [Double], at: Double)?
    var perPlace = [Double](repeating: .infinity, count: places.count)
    for (pi, at) in places.enumerated() {
        if let s = solve(at: at, reach: 1, power: 1, withShape: false) {
            if hinge == nil || s.sse < hinge!.sse { hinge = (s.sse, s.theta, at) }
            if !shape { perPlace[pi] = s.sse }
        }
        guard shape else { continue }
        for reach in reaches { for power in 1...3 {
            guard let s = solve(at: at, reach: reach, power: power, withShape: true), abs(s.theta[3]) <= 2 * o.mostHeight else { continue }
            perPlace[pi] = min(perPlace[pi], s.sse)
            if best == nil || s.sse < best!.sse { best = (s.sse, s.theta, at, reach, power) }
        } }
    }
    guard let hg = hinge else { return nil }
    let chosenSse = shape ? (best?.sse ?? hg.sse) : hg.sse
    let chosenAt = shape ? (best?.at ?? hg.at) : hg.at
    let dof = Double(max(1, n - 6))
    let limit = chosenSse * (1 + 4 / dof)
    var far = 0.0
    for (pi, at) in places.enumerated() where perPlace[pi] <= limit { far = max(far, abs(at - chosenAt)) }
    let sigma = fixedAt == nil ? max(0.0005, far / 2) : 0.0005
    if shape, let b = best {
        return BlurredCreaseFit(at: near + b.at, turn: b.th[2], height: b.th[3], reach: b.reach, power: b.power,
                                sse: b.sse, sseHinge: hg.sse, sigma: sigma)
    }
    return BlurredCreaseFit(at: near + hg.at, turn: hg.th[2], height: 0, reach: reaches.first ?? 0.01, power: 1,
                            sse: hg.sse, sseHinge: hg.sse, sigma: sigma)
}

// MARK: - Weighing the witnesses

struct CreaseVerdict {
    var at: Double
    var sigma: Double
    /// The witnesses the place was taken from; empty when it is depth's own.
    var by: [String]
    /// The widest gap between the confident witnesses, meters.
    var spread: Double?
}

/// Settles a crease's place from what the witnesses said. `votes` are (name, place,
/// sigma); "depth" is the fallback and never outvotes the others. Witnesses that do not
/// agree with each other leave the place with depth.
func settleCrease(depth: Double, votes: [(witness: String, at: Double, sigma: Double)],
                  options o: CreaseWitnessOptions) -> CreaseVerdict {
    let sharp = votes.filter { $0.witness != "depth" }
    guard !sharp.isEmpty else { return CreaseVerdict(at: depth, sigma: 0.008, by: [], spread: nil) }
    var spread: Double?
    if sharp.count >= 2 { spread = (sharp.map { $0.at }.max() ?? 0) - (sharp.map { $0.at }.min() ?? 0) }
    // The largest company of witnesses that agree, by weight.
    var best: (weight: Double, members: [Int])?
    for seed in sharp.indices {
        let members = sharp.indices.filter { abs(sharp[$0].at - sharp[seed].at) <= max(o.agree, 2 * (sharp[$0].sigma + sharp[seed].sigma)) }
        let weight = members.reduce(0.0) { $0 + 1 / (sharp[$1].sigma * sharp[$1].sigma) }
        if best == nil || members.count > best!.members.count || (members.count == best!.members.count && weight > best!.weight) {
            best = (weight, members)
        }
    }
    guard let b = best else { return CreaseVerdict(at: depth, sigma: 0.008, by: [], spread: spread) }
    // Two that disagree and no third to settle it: neither is believed.
    if sharp.count >= 2, b.members.count * 2 <= sharp.count {
        return CreaseVerdict(at: depth, sigma: 0.008, by: [], spread: spread)
    }
    var num = 0.0, den = 0.0
    for i in b.members { let w = 1 / (sharp[i].sigma * sharp[i].sigma); num += w * sharp[i].at; den += w }
    // One alone, far from where depth has the sheet turn, is not believed.
    if b.members.count == 1, abs(num / den - depth) > o.lone {
        return CreaseVerdict(at: depth, sigma: 0.008, by: [], spread: spread)
    }
    return CreaseVerdict(at: num / den, sigma: (1 / den).squareRoot(), by: b.members.map { sharp[$0].witness }, spread: spread)
}

// MARK: - On the net

/// A crease's line on the flat sheet: s = at + tilt · (t − tMid).
struct CreaseLine {
    var at: Double
    var tilt: Double
    var tMid: Double
    func s(t: Double) -> Double { at + tilt * (t - tMid) }
}

/// What the witnesses found for the creases of the quick pass, on the net as it stands.
struct CreaseWitnessing {
    /// Height to raise each node by, meters (all zero: nothing to do).
    var lift: [Double]
    /// The creases' places across the flat sheet (the model's s), moved where a witness said so.
    var creaseS: [Double]
    /// Where each crease was found to lie, if a witness placed it: across the sheet at
    /// `at` where t is `tMid`, and `tilt` further for each meter along.
    var lines: [CreaseLine?]
    /// Whether a crease was found a different place from where the net has it.
    var moved = false
    var reports: [CreaseWitnessReport]
    var log: [String]
    var applied: Bool { lift.contains { $0 != 0 } }
}

/// The traced points of the straight things that run across the creases (along s′), with
/// the lever each has on the net's height.
func kinkSamples(mesh: SheetMesh, guides: [MeshGuide], options o: CreaseWitnessOptions) -> [KinkSample] {
    var out: [KinkSample] = []
    let d = mesh.spacing / 2
    for (gi, g) in guides.enumerated() where g.alongS && (g.kind == .side || g.kind == .print) && g.rays.count >= 8 {
        for i in g.rays.indices {
            let su = (mesh.pointTurned(g.sp[i] + d, g.tp[i]) - mesh.pointTurned(g.sp[i] - d, g.tp[i])) / (2 * d)
            let sv = (mesh.pointTurned(g.sp[i], g.tp[i] + d) - mesh.pointTurned(g.sp[i], g.tp[i] - d)) / (2 * d)
            let nrm = su.cross(sv).normalized
            let dn = g.rays[i].dot(nrm)
            guard abs(dn) > 0.2 else { continue }
            let lever = g.rays[i].dot(sv) / (sv.dot(sv) * dn)
            let f = mesh.unturned(g.sp[i], g.tp[i])
            out.append(KinkSample(s: f.s, t: f.t, off: g.tp[i], lever: lever,
                                  sigma: g.kind == .side ? o.sideSigma : o.printSigma, guide: gi))
        }
    }
    return out
}

/// The photo's brightness across one crease, on the flat sheet the net gives.
func creaseStrip(mesh: SheetMesh, page: FlatPage, at c: Double, still: RGB8Image, intrinsics k: Intrinsics,
                 worldToCamera w2c: Mat4, options o: CreaseWitnessOptions) -> CreaseStrip? {
    let ds = 0.0002, dt = 0.001
    let half = o.band + 0.008
    var tLo = Double.infinity, tHi = -Double.infinity, sLo = Double.infinity, sHi = -Double.infinity
    for q in page.corners { tLo = min(tLo, q.y); tHi = max(tHi, q.y); sLo = min(sLo, q.x); sHi = max(sHi, q.x) }
    let inset = 0.008
    let s0 = max(c - half, sLo + 0.004), s1 = min(c + half, sHi - 0.004)
    let nx = Int(((s1 - s0) / ds).rounded(.down)), ny = Int(((tHi - tLo - 2 * inset) / dt).rounded(.down))
    guard nx >= 40, ny >= 24 else { return nil }
    var lum = [Float](repeating: -1, count: nx * ny)
    for y in 0..<ny {
        let t = tLo + inset + Double(y) * dt
        for x in 0..<nx {
            let s = s0 + Double(x) * ds
            guard insideDistance(Vec2(s, t), quad: page.corners) >= 0.004,
                  let uv = k.project(w2c.transformPoint(mesh.point(s: s, t: t))),
                  let v = still.luminance(x: uv.x, y: uv.y) else { continue }
            lum[y * nx + x] = Float(v)
        }
    }
    return CreaseStrip(s0: s0, ds: ds, t0: tLo + inset, dt: dt, nx: nx, ny: ny, lum: lum)
}

/// Asks the witnesses about each crease of the quick pass and fits what they show.
/// `guides` are as traced on `mesh`; `data` the depth points; `relief`, when the
/// capture's photos gave one, the height parallax adds at a world point.
func witnessCreases(mesh: SheetMesh, model: FoldModel, page: FlatPage, creaseS: [Double], guides: [MeshGuide],
                    data: [MeshDatum], still: RGB8Image?, intrinsics k: Intrinsics, worldToCamera w2c: Mat4,
                    relief: ((Vec3) -> Double)? = nil, known: [CreaseLine?]? = nil,
                    options o: CreaseWitnessOptions) -> CreaseWitnessing {
    let nx = mesh.nx, ny = mesh.ny, h = mesh.spacing
    var out = CreaseWitnessing(lift: [Double](repeating: 0, count: nx * ny), creaseS: creaseS, lines: [CreaseLine?](repeating: nil, count: creaseS.count), reports: [], log: [])
    let heightsOnly = known != nil
    guard !creaseS.isEmpty else { return out }
    var sLo = Double.infinity, sHi = -Double.infinity, tLo = Double.infinity, tHi = -Double.infinity
    for q in page.corners { sLo = min(sLo, q.x); sHi = max(sHi, q.x); tLo = min(tLo, q.y); tHi = max(tHi, q.y) }
    let samples = kinkSamples(mesh: mesh, guides: guides, options: o)
    // The depth profile across the creases, a millimetre a bin: each point's height off
    // the model's own surface, set on the model's profile.
    var bins: [Int: [Double]] = [:]
    for q in data where !q.grown {
        let f = model.unfold(q.p)
        guard f.t >= tLo + 0.006, f.t <= tHi - 0.006 else { continue }
        bins[Int((f.s / 0.001).rounded(.down)), default: []].append(f.height)
    }
    let order = creaseS.indices.sorted { creaseS[$0] < creaseS[$1] }
    /// How far either side of crease `j` the straight things are read: to halfway to the next crease at most.
    func reachOf(_ j: Int) -> Double {
        var w = min(o.window, creaseS[j] - sLo - 0.004, sHi - creaseS[j] - 0.004)
        for k in creaseS.indices where k != j { w = min(w, abs(creaseS[k] - creaseS[j]) / 2) }
        return w
    }
    let kinks: [KinkFit?] = creaseS.indices.map { j in
        let w = reachOf(j)
        return w >= 0.025 ? fitKinks(samples: samples, near: [creaseS[j]], lo: creaseS[j] - w, hi: creaseS[j] + w, options: o)[0] : nil
    }
    if !heightsOnly { out.log.append(String(format: "crease witnesses: the page's sides lie %.1f° from square to the quick pass's creases", page.rotation * 180 / Double.pi)) }
    for (rank, j) in order.enumerated() {
        let c = creaseS[j]
        let turnDeg = model.foldAngleDeg(crease: j + 1)
        if abs(turnDeg) < o.minTurnDeg {
            if !heightsOnly { out.log.append(String(format: "crease witnesses: crease %d, which depth put at %.1f mm, turns the sheet by %.1f° only: no fold to ask about, and nothing is changed", rank + 1, (c - sLo) * 1000, abs(turnDeg))) }
            continue
        }
        let lo = rank == 0 ? sLo : 0.5 * (creaseS[order[rank - 1]] + c)
        let hi = rank == order.count - 1 ? sHi : 0.5 * (c + creaseS[order[rank + 1]])
        var votes: [(witness: String, at: Double, sigma: Double)] = []
        var said: [CreaseVote] = []
        func vote(_ name: String, _ at: Double, _ sigma: Double, _ strength: Double) {
            votes.append((name, at, sigma))
            said.append(CreaseVote(witness: name, offsetMM: ((at - c) * 1e5).rounded() / 100, sigmaMM: (sigma * 1e5).rounded() / 100,
                                   strength: (strength * 1000).rounded() / 1000))
        }
        // Kinks.
        func believed(_ f: KinkFit, gain: Double) -> Bool {
            let a = f.heightAt(t: tLo), b = f.heightAt(t: tHi)
            return f.gain >= gain && a * b > 0 && max(abs(a), abs(b)) >= o.minHeight
        }
        func addLift(_ f: KinkFit, _ a: Double, _ b: Double) {
            for jn in 0..<ny { for i in 0..<nx {
                let q = mesh.unturned(mesh.s0 + Double(i) * h, mesh.t0 + Double(jn) * h)
                let shape = creaseShape(q.s - f.at - f.tilt * (q.t - f.tMid), reach: f.reach, power: f.power)
                guard shape > 0 else { continue }
                let share = max(0, min(1, (q.t - tLo) / max(1e-9, tHi - tLo)))
                out.lift[jn * nx + i] += (a + share * (b - a)) * shape
            } }
        }
        if let known {
            // A second look: the place is settled, and only the height is asked.
            guard j < known.count, let line = known[j] else { continue }
            let w = reachOf(j)
            guard w >= 0.025, let f = fitKinks(samples: samples, near: [c], lo: c - w, hi: c + w,
                                               fixed: [(line.at, line.tilt)], options: o)[0] else { continue }
            let a = max(-o.mostHeight, min(o.mostHeight, f.heightAt(t: tLo))), b = max(-o.mostHeight, min(o.mostHeight, f.heightAt(t: tHi)))
            guard believed(f, gain: 0.8 * o.kinkGain) else {
                out.log.append(String(format: "crease witnesses: crease %d, with the net bent where it lies: the straight things show no height there (%.0f%% of their bend)", rank + 1, f.gain * 100))
                continue
            }
            var report = CreaseWitnessReport(index: rank + 1, depthAtMM: ((c - sLo) * 1e4).rounded() / 10, atMM: ((c - sLo) * 1e4).rounded() / 10, votes: [], placedBy: ["kink"])
            report.heightMM = [(a * 1e5).rounded() / 100, (b * 1e5).rounded() / 100]
            report.reachMM = (f.reach * 1e4).rounded() / 10
            report.applied = true
            out.reports.append(report)
            addLift(f, a, b)
            out.log.append(String(format: "crease witnesses: crease %d, with the net bent where it lies, stands %.1f to %.1f mm %@ the net, its flanks bent over %.0f mm (%.0f%% of the straight things' bend): the net is moved to it",
                                  rank + 1, abs(a) * 1000, abs(b) * 1000, f.height > 0 ? "above" : "below", f.reach * 1000, f.gain * 100))
            continue
        }
        var kink = kinks[j]
        var photoTilt: Double?
        if let f = kink, believed(f, gain: o.kinkGain) { vote("kink", f.at, max(f.sigma, 0.001), f.gain) } else { kink = nil }
        // The photo: shading and the crease's own line.
        if !heightsOnly, let img = still,
           let strip = creaseStrip(mesh: mesh, page: page, at: c, still: img, intrinsics: k, worldToCamera: w2c, options: o) {
            if let v = shadeWitness(strip, options: o), abs(v.vote.at - c) <= o.band { vote("shade", v.vote.at, v.vote.sigma, v.vote.strength); photoTilt = v.tilt }
            if let v = lineWitness(strip, options: o), abs(v.vote.at - c) <= o.band { vote("line", v.vote.at, v.vote.sigma, v.vote.strength); photoTilt = v.tilt }
        }
        // Parallax: the ridge of the relief the photos gave, if they gave one.
        if !heightsOnly, let rel = relief {
            var prof: [Double] = [], at: [Double] = []
            var s = c - o.band
            while s <= c + o.band {
                var sum = 0.0, cnt = 0.0
                var t = tLo + 0.02
                while t <= tHi - 0.02 { sum += rel(mesh.point(s: s, t: t)); cnt += 1; t += 0.01 }
                if cnt > 0 { prof.append(sum / cnt); at.append(s) }
                s += 0.001
            }
            if prof.count >= 20 {
                let m = medianOf(prof), sd = max(1e-5, madSigmaOf(prof, about: m))
                if let top = prof.indices.max(by: { abs(prof[$0] - m) < abs(prof[$1] - m) }),
                   abs(prof[top] - m) >= 0.0007, abs(prof[top] - m) >= 5 * sd {
                    vote("parallax", at[top], 0.002, abs(prof[top] - m) / sd)
                }
            }
        }
        // Depth, through its blur: the fallback, and the others' check.
        do {
            // The model's own shape put back: a turn at its crease.
            let d = depthPoints(bins: bins, near: c, window: o.window, turn: model.foldAngleDeg(crease: j + 1) * Double.pi / 180)
            let w = min(o.window, c - lo, hi - c)
            if w >= 0.02, let f = fitBlurredCrease(xs: d.xs, hs: d.hs, ws: d.ws, near: c, band: min(o.band, w - 0.01), window: w,
                                                    blur: o.depthBlur, shape: false, options: o) {
                vote("depth", f.at, max(0.003, f.sigma), 0)
            } else {
                vote("depth", c, 0.008, 0)
            }
        }
        let verdict = settleCrease(depth: c, votes: votes, options: o)
        var moves = false
        var report = CreaseWitnessReport(index: rank + 1, depthAtMM: ((c - sLo) * 1e4).rounded() / 10,
                                         atMM: ((verdict.at - sLo) * 1e4).rounded() / 10, votes: said, placedBy: verdict.by)
        report.spreadMM = verdict.spread.map { ($0 * 1e5).rounded() / 100 }
        // The height: from the kinks, with the place as settled.
        var fit: KinkFit?
        if !verdict.by.isEmpty {
            if let f = kink, verdict.by.contains("kink"), abs(f.at - verdict.at) <= 0.001 {
                fit = f
            } else {
                let w = reachOf(j)
                if w >= 0.025, let f = fitKinks(samples: samples, near: [c], lo: c - w, hi: c + w,
                                                fixed: [(verdict.at, kink?.tilt ?? photoTilt ?? 0)], options: o)[0],
                   believed(f, gain: 0.8 * o.kinkGain) {
                    fit = f
                }
            }
        }
        if let f = fit {
            let a = max(-o.mostHeight, min(o.mostHeight, f.heightAt(t: tLo))), b = max(-o.mostHeight, min(o.mostHeight, f.heightAt(t: tHi)))
            report.heightMM = [(a * 1e5).rounded() / 100, (b * 1e5).rounded() / 100]
            report.reachMM = (f.reach * 1e4).rounded() / 10
            report.applied = true
            out.lines[j] = CreaseLine(at: f.at, tilt: f.tilt, tMid: f.tMid)
            // Found off the line the net bends on, the net is first bent where the
            // crease lies: the height is read after, off a net that had the chance.
            let end = abs(f.tilt) * 0.5 * (tHi - tLo)
            if abs(f.at + f.tilt * (0.5 * (tLo + tHi) - f.tMid) - c) + end >= o.moveCrease {
                moves = true
                out.creaseS[j] = f.at + f.tilt * (0.5 * (tLo + tHi) - f.tMid)
            } else {
                addLift(f, a, b)
            }
        } else if !verdict.by.isEmpty {
            out.lines[j] = CreaseLine(at: verdict.at, tilt: photoTilt ?? 0, tMid: 0.5 * (tLo + tHi))
            if abs(verdict.at - c) + abs(photoTilt ?? 0) * 0.5 * (tHi - tLo) >= o.moveCrease { moves = true; out.creaseS[j] = verdict.at; report.applied = true }
        }
        out.moved = out.moved || moves
        out.reports.append(report)
        let spoke = said.map { v -> String in
            switch v.witness {
            case "kink": return String(format: "kinks in %d straight things %+.1f mm (±%.1f; %.0f%% of their bend)", fit?.guides ?? kink?.guides ?? 0, v.offsetMM, v.sigmaMM, v.strength * 100)
            case "shade": return String(format: "shading step of %.1f%% %+.1f mm", v.strength * 100, v.offsetMM)
            case "line": return String(format: "its own line %+.1f mm (%.0f× noise)", v.offsetMM, v.strength)
            case "parallax": return String(format: "parallax ridge %+.1f mm", v.offsetMM)
            default: return String(format: "depth's turn %+.1f mm (±%.1f)", v.offsetMM, v.sigmaMM)
            }
        }.joined(separator: "; ")
        var line = String(format: "crease witnesses: crease %d, which depth put at %.1f mm: ", rank + 1, (c - sLo) * 1000) + spoke
        if verdict.by.isEmpty {
            line += sharpCount(said) >= 2 ? "; they do not agree, so it stays where depth put it and nothing is changed"
                : sharpCount(said) == 1 ? "; one witness alone, that far from depth's place, is not believed: nothing is changed"
                                          : "; no confident witness, so nothing is changed"
        } else {
            line += String(format: "; placed at %.1f mm by %@", (verdict.at - sLo) * 1000, verdict.by.joined(separator: " and "))
            if let sp = verdict.spread { line += String(format: " (witnesses within %.1f mm)", sp * 1000) }
            if let f = fit, let hm = report.heightMM {
                if moves {
                    line += String(format: ", %.1f° off the line the net bends on: the net is bent there instead, and the height asked again", Maths.atan(f.tilt) * 180 / Double.pi)
                } else {
                    line += String(format: "; the crease stands %.1f to %.1f mm %@ the net, its flanks bent over %.0f mm: the net is moved to it",
                                   abs(hm[0]), abs(hm[1]), f.height > 0 ? "above" : "below", f.reach * 1000)
                }
            } else {
                line += "; the straight things show no height there"
            }
        }
        out.log.append(line)
    }
    return out
}

private func sharpCount(_ v: [CreaseVote]) -> Int { v.filter { $0.witness != "depth" }.count }
