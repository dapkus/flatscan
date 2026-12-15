import Foundation

// Folds on the second axis.
//
// The fold model (FoldModel) sweeps one profile along its creases: every crease it has
// runs the same way. A letter folded in half and then in thirds, or a sheet folded
// lengthwise that was once folded across, has creases both ways. What the model cannot
// hold is left over as the height of the depth points off its surface, and a fold across
// the model's creases shows there as a kink in that height taken along the creases.
//
// The kinks are looked for in strips: one strip for each panel of the model (a wide panel
// is split), because a fold made through a folded stack turns the other way from one
// panel to the next. All strips share the places of the cross folds; each has its own
// tilt and its own angle at each. The result is a second surface: the model's, with each
// strip hinged at the cross folds, and paper lengths kept along both axes.
//
// Nothing here looks at the photo. The net (SheetMesh) starts from this surface instead
// of the model's, and is left free to bend along the cross folds.

public struct CrossFoldOptions {
    /// Look for folds across the model's creases at all. Off until real scans show a gain:
    /// on the one page folded lengthwise it moved print 0.01 mm, and on a crumpled page the
    /// "folds" it found there let the net go 0.8 mm astray.
    public var enabled = false
    /// Most cross folds considered.
    public var maxFolds = 3
    /// Bin of the height profile along the creases, meters.
    public var bin = 0.003
    /// No cross fold nearer than this to the sheet's end or to another, meters.
    public var minPanel = 0.05
    /// A strip is no wider than this, meters.
    public var maxStrip = 0.11
    /// A cross fold is taken when the depth points come this much nearer the surface
    /// for it (root of the mean squared height it explains), meters, …
    public var minGain = 0.0006
    /// … and it turns the paper by at least this much, degrees (the strips' mean), …
    public var minAngleDeg = 3.0
    /// … and it explains at least this share of what was left before it.
    public var minShare = 0.12
    /// A fold runs from side to side: every strip must turn at it by at least this
    /// share of `minAngleDeg` (either way). A lifted corner turns one strip only.
    public var everyStrip = 0.6
    /// Heights further than this off the model say nothing (table, a hand), meters.
    public var reach = 0.03
    /// The net bends freely along a cross fold of at least this angle, degrees.
    public var freeAngleDeg = 4.0
    /// Start the net from the hinged surface (false: only leave it free to bend there).
    public var startHinged = false
    public init() {}
}

/// The model's surface hinged again across its creases.
public struct CrossFold {
    /// Places of the cross folds along the crease direction, meters (the model's t,
    /// measured on the model's surface, before any of them is opened), ascending.
    public var knots: [Double]
    /// The strips: where each begins and ends across the model's creases (flat s).
    public var stripEdges: [Double]
    /// For each strip: height at `centre`, slope there, and the change of slope at each knot.
    public var base: [Double]
    public var slope: [Double]
    public var turn: [[Double]]
    /// The place along t where flat and folded coordinates agree.
    public var centre: Double
    /// Height the folds explain, RMS over the depth points, meters; and what is left.
    public var gain: Double
    public var left: Double

    /// The fold at knot `k`, degrees, the strips' mean of the size; signed by the widest agreement.
    public func angleDeg(_ k: Int) -> Double {
        var sum = 0.0, signed = 0.0
        for p in turn.indices {
            let a = foldAngle(strip: p, knot: k)
            sum += abs(a); signed += a
        }
        let n = Double(max(1, turn.count))
        return (signed >= 0 ? 1 : -1) * sum / n
    }

    /// A strip's slope at x (not at a knot), and its height off the model's surface.
    func slopeAt(strip p: Int, _ x: Double) -> Double {
        var v = slope[p]
        for (j, c) in knots.enumerated() {
            if c >= centre { if x > c { v += turn[p][j] } } else if x < c { v -= turn[p][j] }
        }
        return v
    }

    func height(strip p: Int, _ x: Double) -> Double {
        var v = base[p] + slope[p] * (x - centre)
        for (j, c) in knots.enumerated() {
            if c >= centre { if x > c { v += turn[p][j] * (x - c) } } else if x < c { v += turn[p][j] * (c - x) }
        }
        return v
    }

    func foldAngle(strip p: Int, knot k: Int) -> Double {
        let e = 1e-7
        return (atan(slopeAt(strip: p, knots[k] + e)) - atan(slopeAt(strip: p, knots[k] - e))) * 180 / Double.pi
    }

    /// A strip's shape at flat t (paper length from `centre`): where it lies along the
    /// crease direction, and how far off the model's surface.
    func shape(strip p: Int, flatT: Double) -> (t: Double, h: Double) {
        var x = centre, left = abs(flatT - centre)
        let dir: Double = flatT >= centre ? 1 : -1
        let ahead = knots.filter { dir > 0 ? $0 > centre : $0 < centre }.sorted { dir > 0 ? $0 < $1 : $0 > $1 }
        for c in ahead + [dir * Double.infinity] {
            let m = slopeAt(strip: p, x + dir * 1e-7)
            let stretch = (1 + m * m).squareRoot()
            if abs(c - x) * stretch >= left { x += dir * left / stretch; break }
            left -= abs(c - x) * stretch
            x = c
        }
        return (x, height(strip: p, x))
    }

    /// The shape at flat (s, t): the strips' shapes run into one another across s.
    public func shape(s: Double, flatT: Double) -> (t: Double, h: Double) {
        let n = base.count
        guard n > 1 else { return shape(strip: 0, flatT: flatT) }
        func mid(_ p: Int) -> Double { 0.5 * (stripEdges[p] + stripEdges[p + 1]) }
        if s <= mid(0) { return shape(strip: 0, flatT: flatT) }
        if s >= mid(n - 1) { return shape(strip: n - 1, flatT: flatT) }
        var p = 0
        while p + 2 < n, s > mid(p + 1) { p += 1 }
        let f = (s - mid(p)) / max(1e-9, mid(p + 1) - mid(p))
        let a = shape(strip: p, flatT: flatT), b = shape(strip: p + 1, flatT: flatT)
        return (a.t + f * (b.t - a.t), a.h + f * (b.h - a.h))
    }

    /// Flat t (paper length from the centre) of the place that lies at `t` along the
    /// crease direction: the inverse of `shape`'s first part.
    public func flatT(s: Double, t: Double) -> Double {
        func one(_ p: Int) -> Double {
            let dir: Double = t >= centre ? 1 : -1
            let between = knots.filter { dir > 0 ? ($0 > centre && $0 < t) : ($0 < centre && $0 > t) }.sorted { dir > 0 ? $0 < $1 : $0 > $1 }
            var x = centre, len = 0.0
            for q in between + [t] {
                let m = slopeAt(strip: p, x + dir * 1e-7)
                len += abs(q - x) * (1 + m * m).squareRoot()
                x = q
            }
            return centre + dir * len
        }
        let n = base.count
        func mid(_ p: Int) -> Double { 0.5 * (stripEdges[p] + stripEdges[p + 1]) }
        if n == 1 || s <= mid(0) { return one(0) }
        if s >= mid(n - 1) { return one(n - 1) }
        var p = 0
        while p + 2 < n, s > mid(p + 1) { p += 1 }
        let f = (s - mid(p)) / max(1e-9, mid(p + 1) - mid(p))
        return one(p) + f * (one(p + 1) - one(p))
    }

    /// The hinged surface at flat (s, t).
    public func surfacePoint(model: FoldModel, s: Double, t: Double) -> Vec3 {
        let sh = shape(s: s, flatT: t)
        let on = model.surfacePoint(s: s, t: sh.t)
        let d = 0.0005
        let tangent = (model.surfacePoint(s: s + d, t: sh.t) - model.surfacePoint(s: s - d, t: sh.t)).normalized
        let normal = model.profileAxis * (-tangent.dot(model.normalAxis)) + model.normalAxis * tangent.dot(model.profileAxis)
        return on + normal * sh.h
    }

    /// Flat t of a knot: its paper distance from the centre, the strips' mean.
    public func flatT(knot k: Int) -> Double {
        var sum = 0.0
        for p in base.indices { sum += flatT(s: 0.5 * (stripEdges[p] + stripEdges[p + 1]), t: knots[k]) }
        return sum / Double(max(1, base.count))
    }
}

/// Looks for folds across the model's creases in the heights of `points` off the model,
/// inside `bounds` (the model's flat coordinates). Nil when there is none worth taking.
public func findCrossFold(model: FoldModel, points: [Vec3], weights: [Double]?, bounds: FlatBounds,
                          skip: ((Vec3) -> Bool)? = nil, options o: CrossFoldOptions = CrossFoldOptions()) -> CrossFold? {
    guard o.enabled, o.maxFolds >= 1, bounds.width >= 3 * o.minPanel, bounds.length > 0.02 else { return nil }
    // The strips: the model's panels, the wide ones split evenly.
    var edges: [Double] = [bounds.sMin]
    let creases = (1..<max(1, model.panelCount)).map { model.arc[$0] }.filter { $0 > bounds.sMin + 0.015 && $0 < bounds.sMax - 0.015 }
    for e in creases + [bounds.sMax] {
        let from = edges.last!
        let parts = max(1, Int(((e - from) / o.maxStrip).rounded(.up)))
        for q in 1...parts { edges.append(from + (e - from) * Double(q) / Double(parts)) }
    }
    let strips = edges.count - 1
    let nb = max(3, Int((bounds.width / o.bin).rounded(.up)))
    let bw = bounds.width / Double(nb)
    let centre = 0.5 * (bounds.tMin + bounds.tMax)
    var sum = [[Double]](repeating: [Double](repeating: 0, count: nb), count: strips)
    var wsum = sum
    let step = max(1, points.count / 60_000)
    var i = 0
    while i < points.count {
        defer { i += step }
        let w = weights?[i] ?? 1
        guard w > 0 else { continue }
        if let sk = skip, sk(points[i]) { continue }
        let f = model.unfold(points[i])
        guard f.s >= bounds.sMin, f.s <= bounds.sMax, f.t >= bounds.tMin, f.t < bounds.tMax, abs(f.height) <= o.reach else { continue }
        var p = 0
        while p + 1 < strips, f.s >= edges[p + 1] { p += 1 }
        let b = min(nb - 1, Int((f.t - bounds.tMin) / bw))
        sum[p][b] += w * f.height; wsum[p][b] += w
    }
    // Weights as shares of the whole, so gains are mean squares over the depth points.
    var total = 0.0
    for p in 0..<strips { for b in 0..<nb { total += wsum[p][b] } }
    guard total > 0 else { return nil }
    var x = [Double](repeating: 0, count: nb)
    for b in 0..<nb { x[b] = bounds.tMin + (Double(b) + 0.5) * bw - centre }
    var mean = sum
    var filled = [Int](repeating: 0, count: strips)
    for p in 0..<strips { for b in 0..<nb {
        mean[p][b] = wsum[p][b] > 0 ? sum[p][b] / wsum[p][b] : 0
        wsum[p][b] /= total
        if wsum[p][b] > 0 { filled[p] += 1 }
    } }
    // A strip with too little in it to carry a tilt and folds says nothing.
    let used = (0..<strips).filter { filled[$0] >= max(8, nb / 3) }
    guard !used.isEmpty else { return nil }

    /// Least squares of every strip on [1, x, hinge at each knot]; the sum of squares left.
    func fit(_ knots: [Double]) -> (sse: Double, theta: [[Double]])? {
        let m = 2 + knots.count
        var sse = 0.0
        var thetas = [[Double]](repeating: [Double](repeating: 0, count: m), count: strips)
        for p in used {
            var a = [Double](repeating: 0, count: m * m), r = [Double](repeating: 0, count: m)
            var yy = 0.0
            var row = [Double](repeating: 0, count: m)
            for b in 0..<nb where wsum[p][b] > 0 {
                row[0] = 1; row[1] = x[b]
                // Hinges measured from the centre (x = 0): see `CrossFold.height`.
                for (j, c) in knots.enumerated() { row[2 + j] = c >= 0 ? max(0, x[b] - c) : max(0, c - x[b]) }
                let w = wsum[p][b], y = mean[p][b]
                for u in 0..<m { r[u] += w * row[u] * y; for v in 0..<m { a[u * m + v] += w * row[u] * row[v] } }
                yy += w * y * y
            }
            for u in 0..<m { a[u * m + u] += 1e-12 }
            guard let th = solveLinearSystem(a, r, n: m) else { return nil }
            var e = yy
            for u in 0..<m { e -= th[u] * r[u] }
            sse += max(0, e)
            thetas[p] = th
        }
        return (sse, thetas)
    }
    guard let flat = fit([]) else { return nil }
    if ProcessInfo.processInfo.environment["FLATSCAN_CROSS_DEBUG"] != nil {
        for p in 0..<strips {
            var line = String(format: "CROSSDBG strip %d (s %.0f…%.0f mm), height off the model by t, mm:", p, edges[p] * 1000, edges[p + 1] * 1000)
            for b in Swift.stride(from: 0, to: nb, by: 2) { line += wsum[p][b] > 0 ? String(format: " %.0f:%.1f", (x[b] + centre - bounds.tMin) * 1000, mean[p][b] * 1000) : " -" }
            FileHandle.standardError.write((line + "\n").data(using: .utf8)!)
        }
    }
    let lo = bounds.tMin - centre + o.minPanel, hi = bounds.tMax - centre - o.minPanel
    var candidates: [Double] = []
    var c = lo
    while c <= hi { candidates.append(c); c += bw }
    guard !candidates.isEmpty else { return nil }

    var knots: [Double] = []
    var best = flat
    var chosen: (knots: [Double], fit: (sse: Double, theta: [[Double]]))?
    for _ in 0..<o.maxFolds {
        // Add the knot that helps most; then let each knot move once more.
        var add: (Double, (sse: Double, theta: [[Double]]))?
        for c in candidates where !knots.contains(where: { abs($0 - c) < o.minPanel }) {
            if let f = fit(knots + [c]), add == nil || f.sse < add!.1.sse { add = (c, f) }
        }
        guard let got = add else { break }
        var trial = knots + [got.0], trialFit = got.1
        if trial.count > 1 {
            for j in trial.indices {
                for c in candidates {
                    var moved = trial
                    moved[j] = c
                    guard !moved.enumerated().contains(where: { $0.offset != j && abs($0.element - c) < o.minPanel }) else { continue }
                    if let f = fit(moved), f.sse < trialFit.sse { trial = moved; trialFit = f }
                }
            }
        }
        let gain = (max(0, best.sse - trialFit.sse)).squareRoot()
        guard gain >= o.minGain, best.sse - trialFit.sse >= o.minShare * best.sse else { break }
        knots = trial; best = trialFit
        chosen = (trial, trialFit)
    }
    guard let found = chosen else { return nil }

    // In order along t, with each strip's turns; a strip that said nothing copies its neighbour.
    let order = found.knots.indices.sorted { found.knots[$0] < found.knots[$1] }
    var result = CrossFold(knots: order.map { found.knots[$0] + centre }, stripEdges: edges,
                           base: [Double](repeating: 0, count: strips), slope: [Double](repeating: 0, count: strips),
                           turn: [[Double]](repeating: [Double](repeating: 0, count: order.count), count: strips),
                           centre: centre, gain: (max(0, flat.sse - found.fit.sse)).squareRoot(), left: found.fit.sse.squareRoot())
    for p in 0..<strips {
        let from = used.min { abs($0 - p) < abs($1 - p) }!
        let th = found.fit.theta[from]
        result.base[p] = th[0]; result.slope[p] = th[1]
        result.turn[p] = order.map { th[2 + $0] }
    }
    // Keep only folds that turn the paper enough, in every strip; fit again without the others.
    func turns(_ r: CrossFold, _ k: Int) -> Bool {
        abs(r.angleDeg(k)) >= o.minAngleDeg && used.allSatisfy { abs(r.foldAngle(strip: $0, knot: k)) >= o.everyStrip * o.minAngleDeg }
    }
    let keep = result.knots.indices.filter { turns(result, $0) }
    if keep.count < result.knots.count {
        guard !keep.isEmpty else { return nil }
        let kept = keep.map { result.knots[$0] - centre }
        guard let f = fit(kept) else { return nil }
        let gain = (max(0, flat.sse - f.sse)).squareRoot()
        guard gain >= o.minGain, flat.sse - f.sse >= o.minShare * flat.sse else { return nil }
        result.knots = kept.map { $0 + centre }
        result.gain = gain; result.left = f.sse.squareRoot()
        for p in 0..<strips {
            let from = used.min { abs($0 - p) < abs($1 - p) }!
            result.base[p] = f.theta[from][0]; result.slope[p] = f.theta[from][1]
            result.turn[p] = Array(f.theta[from][2...])
        }
        guard result.knots.indices.allSatisfy({ turns(result, $0) }) else { return nil }
    }
    return result
}
