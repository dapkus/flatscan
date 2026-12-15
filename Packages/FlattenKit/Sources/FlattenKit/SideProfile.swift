import Foundation

// Fold length from the paper's own sides (`SheetMeshOptions.sideFine`, off).
//
// A sheet's side is straight on the flat sheet. Seen from above and to one side, a side
// that dips into a fold is drawn bent: the photo shows the fold's whole profile along
// each long side, at the photo's own sharpness, where depth shows a fold a few
// millimetres too shallow or not at all. The net laid on depth is then too short across
// each fold, by the paper the fold's flanks hold.
//
// The first reading of the sides (`tracePageSides`) finds each side to a millimetre, by
// colour, in a small copy of the photo: enough to hold the sides to a rectangle, too
// coarse to name a height (a millimetre across is three of height). Here each station of
// a side is found again in the photo itself, to a fraction of a pixel, as the strongest
// step of brightness across the side. `sideRelief` then reads the height all along each
// side with little smoothing, lays the side's straight line by least squares, and runs
// the height from the one side to the other.

/// Finds each station of the traced sides again in the photo, to a fraction of a pixel:
/// the strongest step of brightness across the side within `sideFineReach` of where the
/// colour put it. A side whose stations mostly show no clear step is returned as it was.
func refineSideTraces(_ traces: [SideTrace], mesh: SheetMesh, still: RGB8Image, intrinsics k: Intrinsics,
                      worldToCamera w2c: Mat4, options o: SheetMeshOptions) -> [SideTrace] {
    let step = 0.0001
    let n = max(8, Int((o.sideFineReach / step).rounded()))
    // The step is measured between two runs of this many samples, a sample apart.
    let run = 3
    var out = traces
    for (ti, tr) in traces.enumerated() where tr.found.count >= 8 {
        let side = tr.side
        // Brightness across the side at each station, from inside the paper outward.
        var grads: [[Double]?] = []
        grads.reserveCapacity(tr.along.count)
        for i in tr.along.indices {
            let u = tr.along[i], q0 = tr.found[i]
            var v = [Double](repeating: 0, count: 2 * n + 1)
            var whole = true
            for m in -n...n {
                let q = q0 + side.outward * Double(m) * step
                let p = side.alongT ? mesh.pointTurned(q, u) : mesh.pointTurned(u, q)
                guard let uv = k.project(w2c.transformPoint(p)), let l = still.luminance(x: uv.x, y: uv.y) else { whole = false; break }
                v[m + n] = l
            }
            guard whole else { grads.append(nil); continue }
            var g = [Double](repeating: 0, count: 2 * n + 1)
            for m in (run + 1)..<(2 * n - run) {
                var a = 0.0, b = 0.0
                for d in 1...run { a += v[m + d]; b += v[m - d] }
                g[m] = (a - b) / Double(run)
            }
            grads.append(g)
        }
        // Paper is lighter or darker than what it lies on: the side's own stations say which.
        var vote = 0.0
        for g in grads {
            guard let g = g, let top = g.indices.max(by: { abs(g[$0]) < abs(g[$1]) }) else { continue }
            vote += g[top]
        }
        let sign = vote < 0 ? -1.0 : 1.0
        var at = [Double?](repeating: nil, count: tr.along.count), strength = [Double](repeating: 0, count: tr.along.count)
        for (i, g) in grads.enumerated() {
            guard let g = g, let top = g.indices.max(by: { sign * g[$0] < sign * g[$1] }),
                  top > run + 1, top < 2 * n - run - 1, sign * g[top] > 0 else { continue }
            let a = sign * g[top - 1], b = sign * g[top], c = sign * g[top + 1]
            let bend = a - 2 * b + c
            let off = bend < 0 ? max(-0.5, min(0.5, 0.5 * (a - c) / bend)) : 0
            at[i] = tr.found[i] + side.outward * (Double(top - n) + off) * step
            strength[i] = b
        }
        // A weak step is no edge; a station far from its neighbours is something else.
        let strong = strength.filter { $0 > 0 }.sorted()
        guard strong.count * 2 >= tr.along.count else { continue }
        let least = 0.3 * strong[strong.count / 2]
        var along: [Double] = [], found: [Double] = []
        for i in tr.along.indices {
            guard let q = at[i], strength[i] >= least else { continue }
            var near: [Double] = []
            for j in max(0, i - 6)...min(tr.along.count - 1, i + 6) where j != i {
                if let v = at[j], strength[j] >= least { near.append(v) }
            }
            near.sort()
            if near.count >= 4, abs(q - near[near.count / 2]) > o.sideFineOdd { continue }
            along.append(tr.along[i]); found.append(q)
        }
        guard found.count >= max(8, tr.stations / 2) else { continue }
        out[ti].along = along
        out[ti].found = found
        out[ti].fine = true
    }
    return out
}

/// What one side says of the paper's height off the net, station by station of the net
/// (`n` stations from `a0`, `h` apart), read finely: each traced point names a height by
/// how far it lies off the side's straight line and by its sight line's slant across the
/// side; the line is the least-squares one, laid again without the points that name more
/// than `sideReliefMost`.
func fineSideProfile(mesh: SheetMesh, guide g: MeshGuide, alongS: Bool, stations n: Int, from a0: Double,
                     options o: SheetMeshOptions) -> (e: [Double], said: [Double], across: Double, points: Int)? {
    let h = mesh.spacing
    let a = alongS ? g.sp : g.tp, c = alongS ? g.tp : g.sp
    guard let lo = a.min(), let hi = a.max(), hi - lo >= 0.1 else { return nil }
    var lever = [Double](repeating: 0, count: a.count)
    var use = [Bool](repeating: false, count: a.count)
    for i in a.indices {
        let d = h / 2
        let su = (mesh.pointTurned(g.sp[i] + d, g.tp[i]) - mesh.pointTurned(g.sp[i] - d, g.tp[i])) / (2 * d)
        let sv = (mesh.pointTurned(g.sp[i], g.tp[i] + d) - mesh.pointTurned(g.sp[i], g.tp[i] - d)) / (2 * d)
        let nrm = su.cross(sv).normalized, cross = alongS ? sv : su
        let dn = g.rays[i].dot(nrm)
        guard abs(dn) > 0.2 else { continue }
        lever[i] = g.rays[i].dot(cross) / (cross.dot(cross) * dn)
        use[i] = abs(lever[i]) >= o.sideReliefLever
    }
    var ma = 0.0, mc = 0.0, slope = 0.0
    for _ in 0..<3 {
        var m = 0.0, sa = 0.0, sc = 0.0
        for i in a.indices where use[i] { m += 1; sa += a[i]; sc += c[i] }
        guard m >= 20 else { return nil }
        ma = sa / m; mc = sc / m
        var saa = 0.0, sac = 0.0
        for i in a.indices where use[i] { saa += (a[i] - ma) * (a[i] - ma); sac += (a[i] - ma) * (c[i] - mc) }
        guard saa > 0 else { return nil }
        slope = sac / saa
        var dropped = false
        for i in a.indices where use[i] && abs(c[i] - mc - slope * (a[i] - ma)) > o.sideReliefMost * abs(lever[i]) { use[i] = false; dropped = true }
        if !dropped { break }
    }
    var num = [Double](repeating: 0, count: n), den = [Double](repeating: 0, count: n)
    var points = 0
    let reach = o.sideFineAlong
    for i in a.indices where use[i] {
        points += 1
        let r = c[i] - mc - slope * (a[i] - ma)
        let k0 = max(0, Int(((a[i] - 2.5 * reach - a0) / h).rounded(.up)))
        let k1 = min(n - 1, Int(((a[i] + 2.5 * reach - a0) / h).rounded(.down)))
        guard k0 <= k1 else { continue }
        for k in k0...k1 {
            let da = (a0 + Double(k) * h - a[i]) / reach
            let w = exp(-0.5 * da * da)
            num[k] -= w * r * lever[i]; den[k] += w * lever[i] * lever[i]
        }
    }
    guard points >= 20 else { return nil }
    let across = c.sorted()[c.count / 2]
    let least = 0.02 * o.sideReliefLever * o.sideReliefLever
    return ((0..<n).map { den[$0] > least ? num[$0] / den[$0] : 0 }, den.map { $0 > least ? 1 : 0 }, across, points)
}

/// The net with its strips along two opposite sides laid straight on from inside: each
/// line of nodes across the sheet (across the sides that run along s′, `alongS`, or
/// along t′) is carried on, from `sideFineInset` inside the page's side outward, as the
/// straight line through its next `sideFineFit` of nodes further in.
///
/// Depth is least sure in the last centimetres before a side: beside a lifted edge it
/// mixes paper with the table, and where such readings are floors only the net's rim is
/// free. A fold runs from side to side, so the height the sides name is read against
/// the net as it lies inside, carried on to the sides, not against its rim.
///
/// With `lean`, the lines carried on are the leaning ones a fold's height runs along
/// (`SideLean`), not the net's own lines of nodes: a line of nodes that crosses a
/// leaning fold is not straight.
func ruledNet(_ mesh: SheetMesh, bounds b: FlatBounds, alongS: Bool, lean: SideLean?, options o: SheetMeshOptions) -> SheetMesh {
    let h = mesh.spacing, nx = mesh.nx, ny = mesh.ny
    let count = alongS ? ny : nx, origin = alongS ? mesh.t0 : mesh.s0
    let low = alongS ? b.tMin : b.sMin, high = alongS ? b.tMax : b.sMax
    let fit = max(2, Int((o.sideFineFit / h).rounded()))
    let first = Int(((low + o.sideFineInset - origin) / h).rounded(.up)), last = Int(((high - o.sideFineInset - origin) / h).rounded(.down))
    guard first >= 0, last < count, last - first >= 2 * fit else { return mesh }
    var out = mesh
    for f in 0..<(alongS ? nx : ny) {
        func index(_ m: Int) -> Int { alongS ? m * nx + f : f * nx + m }
        /// The net at node `m` across, `x` (in nodes) along.
        func at(_ m: Int, _ x: Double) -> Vec3 {
            let top = Double((alongS ? nx : ny) - 1)
            let c = max(0, min(top, x)), k = min(Int(top) - 1, Int(c)), t = c - Double(k)
            let p0 = alongS ? mesh.nodes[m * nx + k] : mesh.nodes[k * nx + m], p1 = alongS ? mesh.nodes[m * nx + k + 1] : mesh.nodes[(k + 1) * nx + m]
            return p0 + (p1 - p0) * t
        }
        for (from, outside) in [(first, Array(0..<first)), (last - fit, Array((last + 1)..<max(last + 1, count)))] where !outside.isEmpty {
            // The least-squares straight line through nodes from ... from + fit.
            let mid = Double(from) + Double(fit) / 2
            func line(_ point: (Int) -> Vec3) -> (mean: Vec3, slope: Vec3) {
                var mean = Vec3(0, 0, 0), slope = Vec3(0, 0, 0), sxx = 0.0
                for m in from...(from + fit) { mean = mean + point(m) / Double(fit + 1) }
                for m in from...(from + fit) {
                    let d = Double(m) - mid
                    slope = slope + (point(m) - mean) * d; sxx += d * d
                }
                return (mean, slope / sxx)
            }
            guard let lean = lean, lean.high - lean.low > 0.05 else {
                let l = line { mesh.nodes[index($0)] }
                for m in outside { out.nodes[index(m)] = l.mean + l.slope * (Double(m) - mid) }
                continue
            }
            func share(_ m: Int) -> Double { (origin + Double(m) * h - lean.low) / (lean.high - lean.low) }
            for m in outside {
                // The leaning line through this node leaves the low side at station u.
                var u = Double(f)
                for _ in 0..<3 { u = Double(f) - share(m) * lean.lag(u) }
                let lag = lean.lag(u)
                let l = line { at($0, u + share($0) * lag) }
                out.nodes[index(m)] = l.mean + l.slope * (Double(m) - mid)
            }
        }
    }
    return out
}

/// What brings the net's strips along two opposite sides onto `ruled` (see `ruledNet`),
/// as a height at each node along the net's normal, less its straight line along each
/// fibre that runs along the sides: a side names heights only up to a straight line, so
/// a strip that stands off evenly all along (a curled edge) is left as depth has it.
func stripLift(mesh: SheetMesh, ruled: SheetMesh, bounds b: FlatBounds, alongS: Bool) -> [Double] {
    let h = mesh.spacing, nx = mesh.nx, ny = mesh.ny
    var lift = [Double](repeating: 0, count: nx * ny)
    let len = alongS ? nx : ny, origin = alongS ? mesh.s0 : mesh.t0
    let i0 = max(0, Int((((alongS ? b.sMin : b.tMin) - origin) / h).rounded(.up))), i1 = min(len - 1, Int((((alongS ? b.sMax : b.tMax) - origin) / h).rounded(.down)))
    guard i1 - i0 >= 4 else { return lift }
    for f in 0..<(alongS ? ny : nx) {
        func index(_ m: Int) -> Int { alongS ? f * nx + m : m * nx + f }
        var d = [Double](repeating: 0, count: len)
        var any = false
        for m in 0..<len {
            let k = index(m)
            let off = ruled.nodes[k] - mesh.nodes[k]
            guard off.length > 1e-9 else { continue }
            let i = k % nx, j = k / nx
            let su = ruled.nodes[j * nx + min(nx - 1, i + 1)] - ruled.nodes[j * nx + max(0, i - 1)]
            let sv = ruled.nodes[min(ny - 1, j + 1) * nx + i] - ruled.nodes[max(0, j - 1) * nx + i]
            d[m] = off.dot(su.cross(sv).normalized); any = true
        }
        guard any else { continue }
        let c = Double(i1 - i0 + 1), mid = Double(i0 + i1) / 2
        var mean = 0.0, sxx = 0.0, sxy = 0.0
        for m in i0...i1 { mean += d[m] / c }
        for m in i0...i1 { sxx += (Double(m) - mid) * (Double(m) - mid); sxy += (Double(m) - mid) * (d[m] - mean) }
        let slope = sxy / sxx
        for m in 0..<len {
            let at = max(i0, min(i1, m))
            lift[index(m)] = d[at] - mean - slope * (Double(at) - mid)
        }
    }
    return lift
}
